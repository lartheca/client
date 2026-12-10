import 'package:flutter/material.dart';

class AccountAdminDialog extends StatefulWidget {
  const AccountAdminDialog({super.key, required this.account});
  final Map<String, Object?> account;

  @override
  State<AccountAdminDialog> createState() => _AccountAdminDialogState();
}

class _AccountAdminDialogState extends State<AccountAdminDialog> {
  late bool _disabled = widget.account['disabled'] == true;
  late bool _approve = widget.account['can_approve_devices'] == true;
  late DateTime? _expiry = DateTime.tryParse(widget.account['expires_at']?.toString() ?? '');
  bool _confirm = false;

  Future<void> _pickExpiry() async {
    final now = DateTime.now();
    final selected = await showDatePicker(
      context: context,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: DateTime(now.year + 20),
      initialDate: _expiry != null && _expiry!.isAfter(now) &&
          _expiry!.isBefore(DateTime(now.year + 20)) ? _expiry!.toLocal() : now,
    );
    if (!mounted || selected == null) return;
    setState(() {
      // Expiration occurs at the end of the selected local calendar day.
      _expiry = DateTime(selected.year, selected.month, selected.day + 1).toUtc();
      _confirm = false;
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Manage ${widget.account['display_name'] ?? 'account'}'),
    content: SizedBox(width: 440, child: SingleChildScrollView(child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(widget.account['email']?.toString() ?? ''),
        const SizedBox(height: 16),
        SwitchListTile(
          title: const Text('Suspend account'),
          subtitle: const Text('Blocks authentication without deleting data.'),
          value: _disabled,
          onChanged: (v) => setState(() { _disabled = v; _confirm = false; }),
        ),
        SwitchListTile(
          title: const Text('Approve own devices'),
          subtitle: const Text('Only requests addressed to this account.'),
          value: _approve,
          onChanged: (v) => setState(() { _approve = v; _confirm = false; }),
        ),
        ListTile(
          title: const Text('Account expiration'),
          subtitle: Text(_expiry == null ? 'No expiration' : _expiry!.toLocal().toString()),
          trailing: IconButton(icon: const Icon(Icons.calendar_today), onPressed: _pickExpiry),
          onTap: _pickExpiry,
        ),
        if (_expiry != null) TextButton(onPressed: () => setState(() { _expiry = null; _confirm = false; }),
          child: const Text('Remove expiration')),
        const Divider(),
        CheckboxListTile(
          title: const Text('I understand that saving revokes existing sessions and targeted pairing tickets.'),
          value: _confirm,
          onChanged: (v) => setState(() => _confirm = v ?? false),
        ),
      ],
    ))),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      FilledButton(onPressed: !_confirm ? null : () => Navigator.pop(context, <String, Object?>{
        'disabled': _disabled, 'can_approve_devices': _approve,
        'expires_at': _expiry?.toUtc().toIso8601String(),
      }), child: const Text('Save account')),
    ],
  );
}
