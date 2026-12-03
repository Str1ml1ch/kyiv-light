import 'package:firebase_auth/firebase_auth.dart';
import 'package:material_ui/material_ui.dart';

import 'account_service.dart';

class AccountDialog extends StatefulWidget {
  const AccountDialog({required this.account, super.key});

  final AccountService account;

  @override
  State<AccountDialog> createState() => _AccountDialogState();
}

class _AccountDialogState extends State<AccountDialog> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _creating = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      if (mounted) Navigator.of(context).pop();
    } on FirebaseAuthException catch (error) {
      setState(() => _error = error.message ?? 'Не вдалося увійти.');
    } catch (_) {
      setState(
        () => _error =
            'Не вдалося увійти. Перевірте з’єднання та налаштування Google.',
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(_creating ? 'Створити акаунт' : 'Увійти'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _email,
              keyboardType: TextInputType.emailAddress,
              autofillHints: const [AutofillHints.email],
              decoration: const InputDecoration(labelText: 'Електронна пошта'),
            ),
            TextField(
              controller: _password,
              obscureText: true,
              autofillHints: const [AutofillHints.password],
              decoration: const InputDecoration(labelText: 'Пароль'),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  _error!,
                  style: const TextStyle(color: Color(0xFFFDA4AF)),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy
              ? null
              : () => setState(() => _creating = !_creating),
          child: Text(_creating ? 'Уже є акаунт' : 'Створити акаунт'),
        ),
        OutlinedButton(
          onPressed: _busy
              ? null
              : () => _run(() => widget.account.signInWithGoogle()),
          child: const Text('Google'),
        ),
        FilledButton(
          onPressed: _busy
              ? null
              : () => _run(
                  () => _creating
                      ? widget.account.createAccount(
                          _email.text,
                          _password.text,
                        )
                      : widget.account.signInWithEmail(
                          _email.text,
                          _password.text,
                        ),
                ),
          child: Text(
            _busy
                ? 'Зачекайте…'
                : _creating
                ? 'Створити'
                : 'Увійти',
          ),
        ),
      ],
    );
  }
}
