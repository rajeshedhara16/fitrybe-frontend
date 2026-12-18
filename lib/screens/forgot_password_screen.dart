import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import 'auth_screens.dart';
import '../services/api_service.dart';
import '../services/session_service.dart';
import '../widgets/auth_form.dart';

/// Resetting a forgotten password with a code emailed to the account address.
class ForgotPasswordScreen extends StatefulWidget {
  const ForgotPasswordScreen({
    super.key,
    this.initialEmail,
    this.isSettingFirstPassword = false,
  });

  /// Carried over from the sign-in form, so nobody types their address twice.
  final String? initialEmail;

  /// True when reached from Account & Security by someone whose account has no
  /// password, because they signed up with Google or Apple.
  ///
  /// The mechanics are identical, a code to the address on file and then a new
  /// password, but the words are not. Someone who never had a password has not
  /// forgotten one, and reassuring them about a problem they do not have reads
  /// as a wrong turn.
  final bool isSettingFirstPassword;

  @override
  State<ForgotPasswordScreen> createState() => _ForgotPasswordScreenState();
}

enum _Stage { email, code }

class _ForgotPasswordScreenState extends State<ForgotPasswordScreen> {
  final _emailFormKey = GlobalKey<FormState>();
  final _codeFormKey = GlobalKey<FormState>();

  final _emailController = TextEditingController();
  final _codeController = TextEditingController();
  final _passwordController = TextEditingController();
  final _confirmController = TextEditingController();

  final _emailFocus = FocusNode();
  final _codeFocus = FocusNode();
  final _passwordFocus = FocusNode();
  final _confirmFocus = FocusNode();

  _Stage _stage = _Stage.email;
  bool _isLoading = false;
  String _sentMessage = '';

  @override
  void initState() {
    super.initState();
    _emailController.text = widget.initialEmail?.trim() ?? '';
  }

  @override
  void dispose() {
    _emailController.dispose();
    _codeController.dispose();
    _passwordController.dispose();
    _confirmController.dispose();
    _emailFocus.dispose();
    _codeFocus.dispose();
    _passwordFocus.dispose();
    _confirmFocus.dispose();
    super.dispose();
  }

  String get _email => _emailController.text.trim();

  String? _validateCode(String? value) => (value?.trim().length ?? 0) != 6
      ? 'Enter the 6-digit code from your email'
      : null;

  String? _validatePassword(String? value) {
    if (value == null || value.isEmpty) return 'Please enter a new password';
    if (value.length < 6) return 'Password must be at least 6 characters';
    return null;
  }

  String? _validateConfirmation(String? value) =>
      value != _passwordController.text ? 'Passwords do not match' : null;

  void _goBack() {
    if (_stage == _Stage.code && !_isLoading) {
      setState(() => _stage = _Stage.email);
      return;
    }
    Navigator.pop(context);
  }

  Future<void> _requestCode() async {
    if (_isLoading) return;
    if (!(_emailFormKey.currentState?.validate() ?? false)) {
      _emailFocus.requestFocus();
      return;
    }

    FocusManager.instance.primaryFocus?.unfocus();
    HapticFeedback.lightImpact();
    setState(() => _isLoading = true);
    try {
      final message = await ApiService.requestPasswordReset(_email);
      if (!mounted) return;
      setState(() {
        _sentMessage = message;
        _stage = _Stage.code;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      showAuthError(context, e);
    }
  }

  Future<void> _submitNewPassword() async {
    if (_isLoading) return;
    if (!(_codeFormKey.currentState?.validate() ?? false)) {
      if (_validateCode(_codeController.text) != null) {
        _codeFocus.requestFocus();
      } else if (_validatePassword(_passwordController.text) != null) {
        _passwordFocus.requestFocus();
      } else {
        _confirmFocus.requestFocus();
      }
      return;
    }

    FocusManager.instance.primaryFocus?.unfocus();
    HapticFeedback.lightImpact();
    setState(() => _isLoading = true);
    try {
      await ApiService.resetPassword(
        email: _email,
        code: _codeController.text.trim(),
        newPassword: _passwordController.text,
      );
      final user = await SessionService().load();
      if (!mounted) return;

      landAfterAuth(context, user);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _codeController.clear();
      });
      showAuthError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final onCodeStage = _stage == _Stage.code;
    final isFirstPassword = widget.isSettingFirstPassword;

    final String eyebrow, title, titleAccent, subtitle;
    if (onCodeStage) {
      eyebrow = 'SECURITY CODE';
      title = 'VERIFY ';
      titleAccent = 'CODE';
      subtitle = _sentMessage.isNotEmpty
          ? _sentMessage
          : 'We sent a 6-digit verification code to $_email. Enter it below along with your new password.';
    } else if (isFirstPassword) {
      eyebrow = 'ACCOUNT SECURITY';
      title = 'SET A ';
      titleAccent = 'PASSWORD';
      subtitle =
          "You sign in with a connected account, so you don't have a password yet. Adding one gives you a second way in. We'll email you a code to confirm it's you.";
    } else {
      eyebrow = 'ACCOUNT RECOVERY';
      title = 'FORGOT ';
      titleAccent = 'PASSWORD?';
      subtitle =
          "Don't worry! Enter your registered email address and we'll send you a code to reset your password.";
    }

    return AuthFormLayout(
      eyebrow: eyebrow,
      title: title,
      titleAccent: titleAccent,
      subtitle: subtitle,
      onBack: _goBack,
      form: AnimatedSwitcher(
        duration: const Duration(milliseconds: 300),
        child: onCodeStage ? _buildCodeStage() : _buildEmailStage(),
      ),
      // Under the form so it never takes room from the fields and button.
      alternatives: onCodeStage ? _resendLink() : null,
    );
  }

  Widget _buildEmailStage() {
    return Form(
      key: _emailFormKey,
      child: Column(
        key: const ValueKey('email_stage'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          AuthField(
            label: 'Email',
            hint: 'Enter your email',
            icon: Icons.mail_rounded,
            controller: _emailController,
            focusNode: _emailFocus,
            onSubmit: _requestCode,
            keyboardType: TextInputType.emailAddress,
            autofillHints: const [AutofillHints.email],
            validator: validateEmail,
          ),
          const SizedBox(height: 20),
          AuthPrimaryButton(
            label: widget.isSettingFirstPassword
                ? 'Send Code'
                : 'Send Reset Code',
            isLoading: _isLoading,
            onPressed: _requestCode,
          ),
        ],
      ),
    );
  }

  Widget _buildCodeStage() {
    return Form(
      key: _codeFormKey,
      child: Column(
        key: const ValueKey('code_stage'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          AuthField(
            label: '6-digit Code',
            hint: 'Enter 6-digit code',
            icon: Icons.pin_rounded,
            controller: _codeController,
            focusNode: _codeFocus,
            next: _passwordFocus,
            keyboardType: TextInputType.number,
            maxLength: 6,
            autofillHints: const [AutofillHints.oneTimeCode],
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            style: GoogleFonts.hankenGrotesk(
              color: Colors.white,
              fontSize: 16,
              fontWeight: FontWeight.w600,
              letterSpacing: 3,
            ),
            validator: _validateCode,
          ),
          const SizedBox(height: 10),
          AuthField(
            label: 'New Password',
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
            controller: _confirmController,
            focusNode: _confirmFocus,
            onSubmit: _submitNewPassword,
            isPassword: true,
            autofillHints: const [AutofillHints.newPassword],
            validator: _validateConfirmation,
          ),
          const SizedBox(height: 14),
          AuthPrimaryButton(
            label: widget.isSettingFirstPassword
                ? 'Set Password'
                : 'Reset Password',
            isLoading: _isLoading,
            onPressed: _submitNewPassword,
          ),
        ],
      ),
    );
  }

  Widget _resendLink() {
    return Align(
      alignment: Alignment.centerRight,
      child: TextButton(
        onPressed: _isLoading
            ? null
            : () {
                HapticFeedback.selectionClick();
                setState(() {
                  _stage = _Stage.email;
                  _codeController.clear();
                });
              },
        style: TextButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 4),
        ),
        child: Text(
          "Didn't receive code? Resend",
          style: GoogleFonts.hankenGrotesk(
            color: const Color(0xFFFF5722),
            fontWeight: FontWeight.w600,
            fontSize: 13.5,
          ),
        ),
      ),
    );
  }
}
