import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'home_screen.dart';
import 'forgot_password_screen.dart';
import 'user_details_screen.dart';
import '../services/api_service.dart';
import '../services/apple_auth.dart';
import '../services/google_auth.dart';
import '../services/session_service.dart';
import '../widgets/auth_form.dart';

/// Surfaces backend auth failures (bad credentials, duplicate email,
/// unreachable server) instead of leaving the button silently idle.
void showAuthError(BuildContext context, Object error) {
  debugPrint('AUTH ERROR DETAILS: $error');
  final String message;
  if (error is ApiException) {
    message = error.message;
  } else if (error is Exception) {
    final str = error.toString();
    message = str.startsWith('Exception: ') ? str.substring(11) : str;
  } else {
    message = error.toString();
  }

  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(
        message,
        style: GoogleFonts.hankenGrotesk(
          color: Colors.white,
          fontSize: 13.5,
          fontWeight: FontWeight.w500,
        ),
      ),
      backgroundColor: const Color(0xFF252528),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: Colors.white.withValues(alpha: 0.15)),
      ),
    ),
  );
}

/// Sends the athlete to the feed, or back into the profile wizard if they never
/// finished it. Clears the auth screens behind them either way.
void landAfterAuth(BuildContext context, Map<String, dynamic>? user) {
  final completedOnboarding = user?['onboardingCompleted'] == true;
  Navigator.pushAndRemoveUntil(
    context,
    MaterialPageRoute(
      builder: (context) =>
          completedOnboarding ? const HomeScreen() : const UserDetailsScreen(),
    ),
    (route) => false,
  );
}

/// Signs in with Google, from either the sign-in or the sign-up screen.
///
/// There is no separate Google "sign up": the server attaches the identity to
/// the account that already holds the address, or makes one, so the same call
/// serves both buttons.
///
/// Returns true if the screen should stay in its loading state because a route
/// change is under way. Backing out of the Google sheet returns false with
/// nothing shown, since cancelling is not an error.
Future<bool> _signInWithGoogle(BuildContext context) async {
  try {
    final idToken = await GoogleAuth.idToken();
    if (idToken == null) return false;

    await ApiService.socialLogin('GOOGLE', idToken);
    final user = await SessionService().load();
    if (!context.mounted) return false;

    landAfterAuth(context, user);
    return true;
  } catch (e) {
    if (!context.mounted) return false;
    showAuthError(context, e);
    return false;
  }
}

/// Signs in with Apple, from either the sign-in or the sign-up screen.
///
/// Apple hands over a name only on the very first authorization for this app,
/// so it is passed along here. The server treats it as a hint and uses it only
/// to fill a blank on a brand new account; the identity itself comes out of the
/// token it verified.
Future<bool> _signInWithApple(BuildContext context) async {
  try {
    final credential = await AppleAuth.authorize();
    if (credential == null) return false;

    await ApiService.socialLogin(
      'APPLE',
      credential.identityToken,
      firstName: credential.firstName,
      lastName: credential.lastName,
      // Traded server-side for something revocable, so the account can be
      // revoked with Apple if it is ever deleted. App Review requires that.
      authorizationCode: credential.authorizationCode,
    );
    final user = await SessionService().load();
    if (!context.mounted) return false;

    landAfterAuth(context, user);
    return true;
  } catch (e) {
    if (!context.mounted) return false;
    showAuthError(context, e);
    return false;
  }
}

/// Ways in other than a password, under either form.
///
/// Apple's is required by App Review guideline 4.8 wherever another third-party
/// sign-in is offered. It shows nothing at all off Apple platforms: the Android
/// flow is a browser redirect that is not wired up, and a button that cannot
/// work is worse than no button.
class _SocialSignIn extends StatelessWidget {
  const _SocialSignIn({
    required this.isLoading,
    required this.onGoogle,
    required this.onApple,
  });

  final bool isLoading;
  final VoidCallback onGoogle;
  final VoidCallback onApple;

  @override
  Widget build(BuildContext context) {
    const line = Expanded(child: Divider(color: Color(0xFF2D2D2D)));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 16),
        Row(
          children: [
            line,
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                'Or',
                style: GoogleFonts.hankenGrotesk(
                  color: const Color(0x99FFFFFF),
                  fontSize: 13.5,
                ),
              ),
            ),
            line,
          ],
        ),
        const SizedBox(height: 14),
        _button(
          icon: Image.asset('assets/images/google.png', width: 20, height: 20),
          label: 'Continue with Google',
          onPressed: onGoogle,
        ),
        if (AppleAuth.isSupported) ...[
          const SizedBox(height: 12),
          _button(
            icon: const Icon(Icons.apple, color: Colors.white, size: 22),
            label: 'Continue with Apple',
            onPressed: onApple,
          ),
        ],
      ],
    );
  }

  Widget _button({
    required Widget icon,
    required String label,
    required VoidCallback onPressed,
  }) {
    return OutlinedButton(
      onPressed: isLoading ? null : onPressed,
      style: OutlinedButton.styleFrom(
        side: const BorderSide(color: Color(0xFF2E2E32), width: 1.5),
        minimumSize: const Size.fromHeight(52),
        padding: const EdgeInsets.symmetric(vertical: 13),
        shape: const StadiumBorder(),
        backgroundColor: const Color(0x1AFFFFFF),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          icon,
          const SizedBox(width: 12),
          // Gives way rather than overflowing when the phone's text is large.
          Flexible(
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: GoogleFonts.hankenGrotesk(
                fontSize: 15,
                fontWeight: FontWeight.bold,
                color: Colors.white,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The line at the foot of each screen that leads to the other one.
class _SwitchScreenLink extends StatelessWidget {
  const _SwitchScreenLink({
    required this.question,
    required this.action,
    required this.onPressed,
  });

  final String question;
  final String action;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          question,
          style: GoogleFonts.hankenGrotesk(
            color: const Color(0x99FFFFFF),
            fontSize: 14,
          ),
        ),
        TextButton(
          onPressed: onPressed,
          style: TextButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 8),
          ),
          child: Text(
            action,
            style: GoogleFonts.hankenGrotesk(
              color: const Color(0xFFFF5722),
              fontWeight: FontWeight.bold,
              fontSize: 14,
            ),
          ),
        ),
      ],
    );
  }
}

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _emailFocus = FocusNode();
  final _passwordFocus = FocusNode();
  bool _isLoading = false;

  String? _validatePassword(String? value) =>
      (value ?? '').isEmpty ? 'Please enter your password' : null;

  Future<void> _handleLogin() async {
    if (_isLoading) return;
    if (!(_formKey.currentState?.validate() ?? false)) {
      // Straight to what needs fixing, with the keyboard still up.
      final emailIsFine = validateEmail(_emailController.text) == null;
      (emailIsFine ? _passwordFocus : _emailFocus).requestFocus();
      return;
    }

    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _isLoading = true);
    final email = _emailController.text.trim();

    try {
      // The password goes exactly as typed. Changing or resetting one stores it
      // that way, so tidying it here would lock out anyone whose password
      // starts or ends with a space.
      await ApiService.login(email, _passwordController.text);
      final user = await SessionService().load();
      // Only now worth offering to save.
      TextInput.finishAutofillContext();
      if (!mounted) return;
      setState(() => _isLoading = false);

      // Users who never finished the profile wizard resume it on next sign-in.
      landAfterAuth(context, user);
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      showAuthError(context, e);
    }
  }

  Future<void> _handleGoogle() async {
    setState(() => _isLoading = true);
    final navigated = await _signInWithGoogle(context);
    // Leave the spinner up while the route change runs, so the button cannot be
    // pressed a second time on the way out.
    if (!navigated && mounted) setState(() => _isLoading = false);
  }

  Future<void> _handleApple() async {
    setState(() => _isLoading = true);
    final navigated = await _signInWithApple(context);
    if (!navigated && mounted) setState(() => _isLoading = false);
  }

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    _emailFocus.dispose();
    _passwordFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AuthFormLayout(
      eyebrow: 'WELCOME BACK',
      title: 'SIGN ',
      titleAccent: 'IN',
      subtitle:
          'Sign in to connect with your tribe and track your daily targets.',
      form: Form(
        key: _formKey,
        child: AutofillGroup(
          onDisposeAction: AutofillContextAction.cancel,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AuthField(
                label: 'Email',
                hint: 'Enter your email',
                icon: Icons.mail_rounded,
                controller: _emailController,
                focusNode: _emailFocus,
                next: _passwordFocus,
                keyboardType: TextInputType.emailAddress,
                autofillHints: const [
                  AutofillHints.username,
                  AutofillHints.email,
                ],
                validator: validateEmail,
              ),
              const SizedBox(height: 10),
              AuthField(
                label: 'Password',
                hint: 'Enter your password',
                icon: Icons.lock_rounded,
                controller: _passwordController,
                focusNode: _passwordFocus,
                onSubmit: _handleLogin,
                isPassword: true,
                autofillHints: const [AutofillHints.password],
                validator: _validatePassword,
              ),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: _isLoading
                      ? null
                      // Whatever they already typed comes along, so the address
                      // is not entered twice.
                      : () => Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => ForgotPasswordScreen(
                                initialEmail: _emailController.text,
                              ),
                            ),
                          ),
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                  ),
                  child: Text(
                    'Forgot Password?',
                    style: GoogleFonts.hankenGrotesk(
                      color: const Color(0xFFFF5722),
                      fontWeight: FontWeight.w600,
                      fontSize: 13.5,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 4),
              AuthPrimaryButton(
                label: 'Login',
                isLoading: _isLoading,
                onPressed: _handleLogin,
              ),
            ],
          ),
        ),
      ),
      alternatives: _SocialSignIn(
        isLoading: _isLoading,
        onGoogle: _handleGoogle,
        onApple: _handleApple,
      ),
      footer: _SwitchScreenLink(
        question: "Don't have an account?",
        action: 'Register',
        onPressed: _isLoading
            ? null
            : () => Navigator.pushReplacement(
                  context,
                  MaterialPageRoute(builder: (_) => const RegisterScreen()),
                ),
      ),
    );
  }
}

class RegisterScreen extends StatefulWidget {
  const RegisterScreen({super.key});

  @override
  State<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends State<RegisterScreen> {
  final _formKey = GlobalKey<FormState>();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _confirmPasswordController = TextEditingController();
  final _emailFocus = FocusNode();
  final _passwordFocus = FocusNode();
  final _confirmFocus = FocusNode();
  bool _isLoading = false;

  String? _validatePassword(String? value) {
    if (value == null || value.isEmpty) return 'Please enter your password';
    if (value.length < 6) return 'Password must be at least 6 characters';
    return null;
  }

  String? _validateConfirmation(String? value) {
    if (value == null || value.isEmpty) return 'Please confirm your password';
    if (value != _passwordController.text) return 'Passwords do not match';
    return null;
  }

  Future<void> _handleRegister() async {
    if (_isLoading) return;
    if (!(_formKey.currentState?.validate() ?? false)) {
      // Straight to the first thing that needs fixing.
      if (validateEmail(_emailController.text) != null) {
        _emailFocus.requestFocus();
      } else if (_validatePassword(_passwordController.text) != null) {
        _passwordFocus.requestFocus();
      } else {
        _confirmFocus.requestFocus();
      }
      return;
    }

    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _isLoading = true);
    final email = _emailController.text.trim();

    try {
      await ApiService.register(email, _passwordController.text);
      await SessionService().load();
      // Only now worth offering to save.
      TextInput.finishAutofillContext();
      if (!mounted) return;
      setState(() => _isLoading = false);

      Navigator.pushAndRemoveUntil(
        context,
        MaterialPageRoute(builder: (context) => const UserDetailsScreen()),
        (route) => false,
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      showAuthError(context, e);
    }
  }

  /// Google has no separate sign-up. Someone who already has an account here
  /// gets signed in to it rather than blocked, which is what they meant.
  Future<void> _handleGoogle() async {
    setState(() => _isLoading = true);
    final navigated = await _signInWithGoogle(context);
    if (!navigated && mounted) setState(() => _isLoading = false);
  }

  Future<void> _handleApple() async {
    setState(() => _isLoading = true);
    final navigated = await _signInWithApple(context);
    if (!navigated && mounted) setState(() => _isLoading = false);
  }

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    _confirmPasswordController.dispose();
    _emailFocus.dispose();
    _passwordFocus.dispose();
    _confirmFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AuthFormLayout(
      eyebrow: 'JOIN THE TRYBE',
      title: 'CREATE ',
      titleAccent: 'ACCOUNT',
      subtitle:
          "Thank you for joining our Fitrybe community — let's get you set up.",
      form: Form(
        key: _formKey,
        child: AutofillGroup(
          onDisposeAction: AutofillContextAction.cancel,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AuthField(
                label: 'Email',
                hint: 'Enter your email',
                icon: Icons.mail_rounded,
                controller: _emailController,
                focusNode: _emailFocus,
                next: _passwordFocus,
                keyboardType: TextInputType.emailAddress,
                autofillHints: const [
                  AutofillHints.newUsername,
                  AutofillHints.email,
                ],
                validator: validateEmail,
              ),
              const SizedBox(height: 10),
              AuthField(
                label: 'Password',
                hint: 'At least 6 characters',
                icon: Icons.lock_rounded,
                controller: _passwordController,
                focusNode: _passwordFocus,
                next: _confirmFocus,
                isPassword: true,
                autofillHints: const [AutofillHints.newPassword],
                validator: _validatePassword,
              ),
              const SizedBox(height: 10),
              AuthField(
                label: 'Confirm Password',
                hint: 'Enter it again',
                icon: Icons.lock_rounded,
                controller: _confirmPasswordController,
                focusNode: _confirmFocus,
                onSubmit: _handleRegister,
                isPassword: true,
                autofillHints: const [AutofillHints.newPassword],
                validator: _validateConfirmation,
              ),
              const SizedBox(height: 14),
              AuthPrimaryButton(
                label: 'Create Account',
                isLoading: _isLoading,
                onPressed: _handleRegister,
              ),
            ],
          ),
        ),
      ),
      alternatives: _SocialSignIn(
        isLoading: _isLoading,
        onGoogle: _handleGoogle,
        onApple: _handleApple,
      ),
      footer: _SwitchScreenLink(
        question: 'Already have an account?',
        action: 'Log in',
        onPressed: _isLoading
            ? null
            : () => Navigator.pushReplacement(
                  context,
                  MaterialPageRoute(builder: (_) => const LoginScreen()),
                ),
      ),
    );
  }
}
