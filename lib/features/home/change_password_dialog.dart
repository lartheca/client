import 'dart:convert';

import 'package:flutter/material.dart';

import '../../core/api/native_transport.dart';
import '../../core/design/media_design.dart';

class ChangePasswordDialog extends StatefulWidget {
  const ChangePasswordDialog({
    super.key,
    required this.transport,
    required this.session,
    required this.unlock,
    required this.language,
  });

  final NativeTransport transport;
  final String session;
  final String unlock;
  final String language;

  @override
  State<ChangePasswordDialog> createState() => _ChangePasswordDialogState();
}

class _ChangePasswordDialogState extends State<ChangePasswordDialog> {
  final _current = TextEditingController();
  final _next = TextEditingController();
  final _confirmation = TextEditingController();
  final _form = GlobalKey<FormState>();
  bool _busy = false;
  String? _error;

  String t(String en, String fr) => widget.language == 'fr' ? fr : en;

  @override
  void dispose() {
    _current.dispose();
    _next.dispose();
    _confirmation.dispose();
    super.dispose();
  }

  bool _validBytes(String value) => utf8.encode(value).length <= 1024;

  Future<void> _submit() async {
    if (_busy || !(_form.currentState?.validate() ?? false)) return;
    setState(() { _busy = true; _error = null; });
    FocusScope.of(context).unfocus();
    try {
      final result = await widget.transport.request(
        'PUT', '/api/v1/account/password',
        session: widget.session, unlock: widget.unlock,
        body: jsonEncode({'current_password': _current.text, 'new_password': _next.text}),
      );
      if (!mounted) return;
      if (result['status'] == 204) {
        _current.clear();
        _next.clear();
        _confirmation.clear();
        Navigator.of(context).pop(true);
        return;
      }
      setState(() => _error = switch (result['status']) {
        400 => t('Password format rejected.', 'Format du mot de passe refusé.'),
        401 => t('Sign in again.', 'Reconnectez-vous.'),
        403 => t('Check your current password and unlock your main profile.',
          'Vérifiez votre mot de passe actuel et déverrouillez votre profil principal.'),
        429 => t('Too many attempts. Try again later.', 'Trop de tentatives. Réessayez plus tard.'),
        _ => t('Password change could not be confirmed.', 'La modification du mot de passe n’a pas pu être confirmée.'),
      });
    } catch (_) {
      if (mounted) setState(() => _error = t(
        'Result unknown. Check your credentials before retrying.',
        'Résultat inconnu. Vérifiez vos identifiants avant de réessayer.'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: AlertDialog(
      title: Text(t('Change password', 'Modifier le mot de passe')),
      content: SizedBox(width: 420, child: SingleChildScrollView(
        child: Form(key: _form, child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(t('Other sessions will be signed out. This session stays active.',
              'Les autres sessions seront déconnectées. Cette session restera active.')),
            const SizedBox(height: MediaDesign.space5),
            TextFormField(
              controller: _current, enabled: !_busy, obscureText: true,
              enableSuggestions: false, autocorrect: false,
              autofillHints: const [AutofillHints.password],
              decoration: InputDecoration(labelText: t('Current password', 'Mot de passe actuel')),
              validator: (value) => value == null || value.isEmpty || !_validBytes(value)
                ? t('Enter your current password.', 'Saisissez votre mot de passe actuel.') : null,
            ),
            const SizedBox(height: MediaDesign.space4),
            TextFormField(
              controller: _next, enabled: !_busy, obscureText: true,
              enableSuggestions: false, autocorrect: false,
              autofillHints: const [AutofillHints.newPassword],
              decoration: InputDecoration(labelText: t('New password', 'Nouveau mot de passe')),
              validator: (value) {
                if (value == null || value.runes.length < 12 || !_validBytes(value)) {
                  return t('Use at least 12 characters (maximum 1024 bytes).',
                    'Utilisez au moins 12 caractères (1024 octets maximum).');
                }
                if (value == _current.text) return t('Choose a different password.', 'Choisissez un mot de passe différent.');
                return null;
              },
            ),
            const SizedBox(height: MediaDesign.space4),
            TextFormField(
              controller: _confirmation, enabled: !_busy, obscureText: true,
              enableSuggestions: false, autocorrect: false,
              decoration: InputDecoration(labelText: t('Confirm new password', 'Confirmer le nouveau mot de passe')),
              validator: (value) => value != _next.text
                ? t('Passwords do not match.', 'Les mots de passe ne correspondent pas.') : null,
            ),
            if (_busy) const LinearProgressIndicator(),
            if (_error != null) Padding(padding: const EdgeInsets.only(top: MediaDesign.space4),
              child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
          ],
        )),
      )),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context, false),
          child: Text(MaterialLocalizations.of(context).cancelButtonLabel)),
        FilledButton(onPressed: _busy ? null : _submit,
          child: Text(t('Change password', 'Modifier le mot de passe'))),
      ],
    ),
  );
}
