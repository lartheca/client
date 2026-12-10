import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'profile_avatars.dart';

class CreateProfileDialog extends StatefulWidget {
  const CreateProfileDialog({super.key, this.profile});
  final Map<String, Object?>? profile;

  @override
  State<CreateProfileDialog> createState() => _CreateProfileDialogState();
}

class _CreateProfileDialogState extends State<CreateProfileDialog> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _pin = TextEditingController();
  String _avatar = 'default';
  bool _restricted = false;
  bool _protected = false;
  int _age = 12;
  static const _ageGroups = <int, String>{0: 'All ages', 6: '6+ — Young children', 10: '10+ — Older children', 12: '12+ — Early teens', 16: '16+ — Older teens', 18: '18+ — Adults'};
  bool _changePin = false;
  bool get _editing => widget.profile != null;

  @override
  void initState() {
    super.initState();
    final p = widget.profile;
    if (p == null) return;
    _name.text = p['name']?.toString() ?? '';
    final avatar = p['avatar'];
    if (avatar is String && ProfileAvatars.catalog.containsKey(avatar)) _avatar = avatar;
    final age = p['max_age'];
    if (age is int && age >= 0 && age <= 21) { _age = age; _restricted = true; }
    _protected = p['pin_required'] == true;
  }

  @override
  void dispose() {
    _name.dispose();
    _pin.clear();
    _pin.dispose();
    super.dispose();
  }

  void _submit() {
    if (!_form.currentState!.validate()) return;
    final result = <String, Object?>{
      'name': _name.text.trim(),
      'avatar': _avatar,
      if (!_editing || _changePin) 'pin': _protected ? _pin.text : '',
      'max_age': _restricted ? _age : null,
    };
    _pin.clear();
    Navigator.of(context).pop(result);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(_editing ? 'Edit profile' : 'Add profile'),
    content: SizedBox(
      width: 440,
      child: SingleChildScrollView(
        child: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(child: InkWell(
                borderRadius: BorderRadius.circular(16),
                onTap: () async {
                  final choice = await ProfileAvatars.pick(context, _avatar, _name.text);
                  if (mounted && choice != null) setState(() => _avatar = choice);
                },
                child: Column(children: [
                  Container(
                    width: 88, height: 88,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: ProfileAvatars.catalog[_avatar]!.$3,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Text(ProfileAvatars.symbol(_avatar, _name.text),
                      style: const TextStyle(fontSize: 44, color: Colors.white)),
                  ),
                  const SizedBox(height: 8),
                  const Text('Choose avatar'),
                ]),
              )),
              const SizedBox(height: 24),
              TextFormField(
                controller: _name,
                maxLength: 64,
                decoration: const InputDecoration(labelText: 'Profile name', border: OutlineInputBorder()),
                onChanged: (_) => setState(() {}),
                validator: (value) => value == null || value.trim().isEmpty ||
                    value.trim().runes.length > 64 ||
                    RegExp(r'[\x00-\x1f\x7f-\x9f]').hasMatch(value)
                    ? 'Enter a valid profile name' : null,
              ),
              const SizedBox(height: 8),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Age restriction'),
                subtitle: const Text('Discovery is blocked for restricted profiles until classification filtering is available.'),
                value: _restricted,
                onChanged: (value) => setState(() => _restricted = value),
              ),
              if (_restricted) DropdownButtonFormField<int>(
                initialValue: _age,
                decoration: const InputDecoration(labelText: 'Content age category'),
                items: [
                  for (final group in _ageGroups.entries)
                    DropdownMenuItem(value: group.key, child: Text(group.value)),
                  if (!_ageGroups.containsKey(_age))
                    DropdownMenuItem(value: _age, child: Text('Existing limit: $_age')),
                ],
                onChanged: (value) { if (value != null) setState(() => _age = value); },
              ),
              const SizedBox(height: 12),
              if (_editing) SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Change PIN settings'),
                value: _changePin,
                onChanged: (value) => setState(() { _changePin = value; _pin.clear(); }),
              ),
              if (!_editing || _changePin) SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Require a PIN'),
                value: _protected,
                onChanged: (value) => setState(() {
                  _protected = value;
                  if (!value) _pin.clear();
                }),
              ),
              if (_protected && (!_editing || _changePin)) TextFormField(
                controller: _pin,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                maxLength: 12,
                decoration: const InputDecoration(labelText: 'PIN (4–12 digits)', border: OutlineInputBorder()),
                validator: (value) => value != null && RegExp(r'^[0-9]{4,12}$').hasMatch(value)
                    ? null : 'Enter a PIN with 4–12 digits',
              ),
            ],
          ),
        ),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      FilledButton(onPressed: _submit, child: Text(_editing ? 'Save changes' : 'Create profile')),
    ],
  );
}
