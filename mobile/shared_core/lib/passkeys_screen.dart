import 'package:flutter/material.dart';
import 'package:passkeys/exceptions.dart';
import 'passkey_service.dart';

class PasskeysScreen extends StatefulWidget {
  final PasskeyService? service;
  const PasskeysScreen({super.key, this.service});
  @override
  State<PasskeysScreen> createState() => _PasskeysScreenState();
}

class _PasskeysScreenState extends State<PasskeysScreen> {
  late final PasskeyService _service = widget.service ?? PasskeyService();
  bool _loading = true;
  bool _available = false;
  bool _busy = false;
  String? _error;
  List<Map<String, dynamic>> _keys = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final available = await _service.isAvailable();
      final keys = available ? await _service.list() : <Map<String, dynamic>>[];
      if (!mounted) return;
      setState(() {
        _available = available;
        _keys = keys;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = passkeyErrorMessage(e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _change({String? removeId}) async {
    if (_busy) return;
    final result = await showDialog<(String, String)>(
      context: context,
      builder: (_) => _ConfirmPasskeyDialog(removing: removeId != null),
    );
    if (result == null || !mounted) return;
    setState(() => _busy = true);
    try {
      if (removeId == null) {
        await _service.enroll(result.$1, result.$2);
      } else {
        await _service.remove(removeId, result.$2);
      }
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content:
                Text(removeId == null ? 'Passkey added' : 'Passkey removed')));
      }
    } on PasskeyAuthCancelledException {
      // Cancellation leaves existing credentials and sessions unchanged.
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(passkeyErrorMessage(e))));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Passkeys')),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : ListView(padding: const EdgeInsets.all(24), children: [
                const Text(
                    'Sign in with your fingerprint, face, or device PIN. '
                    'Your password remains available as a fallback.'),
                const SizedBox(height: 20),
                if (_error != null) ...[
                  Text(_error!),
                  TextButton(onPressed: _load, child: const Text('Try again')),
                ] else if (!_available)
                  const Text(
                      'Passkeys are not available for this app or device yet. '
                      'You can continue signing in with your password.')
                else ...[
                  if (_keys.isEmpty) const Text('No passkeys added yet.'),
                  for (final key in _keys)
                    ListTile(
                      leading: const Icon(Icons.key),
                      title: Text(key['label'] as String),
                      trailing: IconButton(
                        tooltip: 'Remove passkey',
                        onPressed: _busy
                            ? null
                            : () => _change(removeId: key['id'] as String),
                        icon: const Icon(Icons.delete_outline),
                      ),
                    ),
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    onPressed:
                        _busy || _keys.length >= 10 ? null : () => _change(),
                    icon: const Icon(Icons.add),
                    label: const Text('Add a passkey'),
                  ),
                ],
                if (_busy) const Center(child: CircularProgressIndicator()),
              ]),
      );
}

class _ConfirmPasskeyDialog extends StatefulWidget {
  final bool removing;
  const _ConfirmPasskeyDialog({required this.removing});
  @override
  State<_ConfirmPasskeyDialog> createState() => _ConfirmPasskeyDialogState();
}

class _ConfirmPasskeyDialogState extends State<_ConfirmPasskeyDialog> {
  final _form = GlobalKey<FormState>();
  final _label = TextEditingController();
  final _password = TextEditingController();
  @override
  void dispose() {
    _label.dispose();
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.removing ? 'Remove passkey?' : 'Add a passkey'),
        content: SingleChildScrollView(
            child: Form(
                key: _form,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                        'Confirm your current password to change your sign-in methods.'),
                    if (!widget.removing)
                      TextFormField(
                        controller: _label,
                        maxLength: 80,
                        decoration:
                            const InputDecoration(labelText: 'Passkey name'),
                        validator: (v) => v == null || v.trim().isEmpty
                            ? 'Enter a name'
                            : null,
                      ),
                    TextFormField(
                      controller: _password,
                      obscureText: true,
                      enableSuggestions: false,
                      autocorrect: false,
                      decoration:
                          const InputDecoration(labelText: 'Current password'),
                      validator: (v) =>
                          v == null || v.isEmpty ? 'Enter your password' : null,
                    ),
                  ],
                ))),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () {
                if (_form.currentState!.validate()) {
                  Navigator.pop(context, (_label.text, _password.text));
                }
              },
              child: Text(widget.removing ? 'Remove' : 'Continue')),
        ],
      );
}
