part of 'main.dart';

class AuthPage extends StatefulWidget {
  const AuthPage({super.key});

  @override
  State<AuthPage> createState() => _AuthPageState();
}

class _AuthPageState extends State<AuthPage> {
  final _formKey = GlobalKey<FormState>();
  final _username = TextEditingController();
  final _password = TextEditingController();
  static final _usernamePattern = RegExp(r'^[a-z0-9._-]{3,32}$');

  bool _busy = false;
  bool _showPassword = false;
  String? _error;
  String? _notice;

  String get _accountUsername => _username.text.trim().toLowerCase();

  @override
  void initState() {
    super.initState();
    _restoreUsername();
  }

  Future<void> _restoreUsername() async {
    try {
      final value = await _secureStorage.read(key: 'last_username');
      if (mounted && !_busy && _username.text.isEmpty && value != null) {
        _username.text = value;
      }
    } catch (_) {
      // Remembering the username is optional.
    }
  }

  Future<String> _resolveAuthEmail(String username) async {
    if (username == 'echelbee') return _supportEmail;
    try {
      final entry = await FirebaseFirestore.instance
          .collection('loginDirectory')
          .doc(username)
          .get(const GetOptions(source: Source.server))
          .timeout(const Duration(seconds: 6));
      final email = entry.data()?['authEmail'];
      if (email is String && email.isNotEmpty) return email;
    } on FirebaseException {
      // Legacy accounts use the original alias.
    } on TimeoutException {
      // Try the original alias if the directory is temporarily unreachable.
    }
    return '$username@users.echelbee.invalid';
  }

  Future<void> _submit() async {
    if (_busy || _formKey.currentState?.validate() != true) return;
    final username = _accountUsername;
    final password = _password.text;
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      await FirebaseAuth.instance.signInWithEmailAndPassword(
        email: await _resolveAuthEmail(username),
        password: password,
      );
      // Establish the MySQL-backed API session using the same successful
      // credential. If that service is not enabled/reachable yet, keep the
      // existing Firebase session working and allow the staged rollout.
      try {
        await establishMilesWebSession(
          username: username,
          password: password,
          platform: kIsWeb ? 'web' : 'android',
        );
      } catch (_) {
        await clearMilesWebSession();
      }
      try {
        await _secureStorage.write(key: 'last_username', value: username);
      } catch (_) {
        // A storage error does not affect the authenticated session.
      }
    } on FirebaseAuthException catch (error) {
      if (mounted) setState(() => _error = _authError(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _forgotPassword() async {
    if (_busy) return;
    final username = _accountUsername;
    if (!_usernamePattern.hasMatch(username)) {
      setState(() {
        _error = null;
        _notice = 'Enter your username first to request help.';
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      if (username == 'echelbee') {
        await FirebaseAuth.instance.sendPasswordResetEmail(
          email: _supportEmail,
        );
        if (mounted) {
          setState(
            () => _notice = 'A password reset link was sent to $_supportEmail.',
          );
        }
      } else {
        await FirebaseFirestore.instance
            .collection('passwordResetRequests')
            .add({
              'username': username,
              'status': 'pending',
              'createdAt': FieldValue.serverTimestamp(),
            });
        if (mounted) {
          setState(
            () => _notice = 'Your password reset request was sent to Admin.',
          );
        }
      }
    } on FirebaseException catch (error) {
      if (mounted) {
        setState(
          () => _error = firestoreActionError(error, 'Your reset request'),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _changeUsername() async {
    _formKey.currentState?.reset();
    setState(() {
      _username.clear();
      _password.clear();
      _showPassword = false;
      _error = null;
      _notice = null;
    });
    try {
      await _secureStorage.delete(key: 'last_username');
    } catch (_) {
      // The input fields have already been cleared.
    }
  }

  void _showFirstLoginHelp() {
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('First time here?'),
        content: const Text(
          'Sign in with the username and password provided by Admin. You can change your password in your profile.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Got it'),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = _portalTheme.value == _PortalTheme.fieldCommandDark;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.all(24),
              children: [
                Row(
                  children: [
                    const Expanded(child: _BrandMark()),
                    IconButton.filledTonal(
                      tooltip: isDark
                          ? 'Switch to light mode'
                          : 'Switch to dark mode',
                      onPressed: _togglePortalAppearance,
                      icon: Icon(
                        isDark
                            ? Icons.light_mode_outlined
                            : Icons.dark_mode_outlined,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 32),
                Text('Sign in', style: theme.textTheme.headlineMedium),
                const SizedBox(height: 16),
                if (_error != null) ...[
                  _NoticeBanner(text: _error!, isError: true),
                  const SizedBox(height: 12),
                ],
                if (_notice != null) ...[
                  _NoticeBanner(text: _notice!),
                  const SizedBox(height: 12),
                ],
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: AutofillGroup(
                      child: Form(
                        key: _formKey,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            TextFormField(
                              controller: _username,
                              enabled: !_busy,
                              autocorrect: false,
                              textInputAction: TextInputAction.next,
                              autofillHints: const [AutofillHints.username],
                              decoration: const InputDecoration(
                                labelText: 'Username',
                                prefixIcon: Icon(Icons.person_outline),
                              ),
                              validator: (value) =>
                                  _usernamePattern.hasMatch(_accountUsername)
                                  ? null
                                  : 'Enter the username provided by Admin.',
                            ),
                            const SizedBox(height: 14),
                            TextFormField(
                              controller: _password,
                              enabled: !_busy,
                              obscureText: !_showPassword,
                              autocorrect: false,
                              enableSuggestions: false,
                              textInputAction: TextInputAction.done,
                              keyboardType: TextInputType.visiblePassword,
                              autofillHints: const [AutofillHints.password],
                              onFieldSubmitted: (_) => _submit(),
                              decoration: InputDecoration(
                                labelText: 'Password',
                                prefixIcon: const Icon(Icons.lock_outline),
                                suffixIcon: IconButton(
                                  tooltip: _showPassword
                                      ? 'Hide password'
                                      : 'Show password',
                                  onPressed: _busy
                                      ? null
                                      : () => setState(
                                          () => _showPassword = !_showPassword,
                                        ),
                                  icon: Icon(
                                    _showPassword
                                        ? Icons.visibility_off_outlined
                                        : Icons.visibility_outlined,
                                  ),
                                ),
                              ),
                              validator: (value) => (value ?? '').isEmpty
                                  ? 'Enter your account password.'
                                  : null,
                            ),
                            const SizedBox(height: 18),
                            FilledButton(
                              onPressed: _busy ? null : _submit,
                              child: Text(_busy ? 'Please wait…' : 'Sign in'),
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              alignment: WrapAlignment.center,
                              children: [
                                TextButton(
                                  onPressed: _busy ? null : _forgotPassword,
                                  child: const Text('Forgot password?'),
                                ),
                                TextButton(
                                  onPressed: _busy ? null : _changeUsername,
                                  child: const Text('Not you?'),
                                ),
                                TextButton(
                                  onPressed: _busy ? null : _showFirstLoginHelp,
                                  child: const Text('First time here?'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
