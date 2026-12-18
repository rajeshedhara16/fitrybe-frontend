import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import 'fitrybe_background.dart';

const Color _accent = Color(0xFFFF5722);

/// What is wrong with an email address, or null when it will do.
///
/// Deliberately loose. The server has the final say, and a strict pattern here
/// mostly turns away real people: addresses with a plus sign, and domains
/// ending in anything longer than four letters. Space around the address is
/// ignored, because phone keyboards add one after filling it in.
String? validateEmail(String? value) {
  final email = value?.trim() ?? '';
  if (email.isEmpty) return 'Please enter your email';
  if (!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email)) {
    return 'Please enter a valid email address';
  }
  return null;
}

/// The page behind signing in, registering and resetting a password.
///
/// Its job is to hold still. The page is laid out for the height of the whole
/// screen whether or not the keyboard is up, so nothing re-centres or resizes
/// while the keyboard slides. Only the scroll offset changes, and only by as
/// much as it takes to keep the [form]'s button above the keyboard. With every
/// field and the button in view at once, moving from one field to the next
/// moves nothing at all.
class AuthFormLayout extends StatefulWidget {
  const AuthFormLayout({
    super.key,
    required this.eyebrow,
    required this.title,
    required this.titleAccent,
    required this.subtitle,
    required this.form,
    this.alternatives,
    this.footer,
    this.onBack,
  });

  final String eyebrow;
  final String title;
  final String titleAccent;
  final String subtitle;

  /// The fields, ending in the button that submits them.
  final Widget form;

  /// Other ways in, under the form. The keyboard may cover these.
  final Widget? alternatives;

  final Widget? footer;

  /// Defaults to leaving the screen.
  final VoidCallback? onBack;

  @override
  State<AuthFormLayout> createState() => _AuthFormLayoutState();
}

class _AuthFormLayoutState extends State<AuthFormLayout>
    with WidgetsBindingObserver {
  /// Kept clear above the focused field and below the button.
  ///
  /// This and the spacing in the form are as tight as they are so that three
  /// fields and a button fit above the keyboard on a 360x740 phone.
  static const double _margin = 12;

  final _scroll = ScrollController();
  final _formKey = GlobalKey();

  bool get _keyboardIsUp => View.of(context).viewInsets.bottom > 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    FocusManager.instance.addListener(_onFocusMoved);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    FocusManager.instance.removeListener(_onFocusMoved);
    _scroll.dispose();
    super.dispose();
  }

  /// Runs for each frame of the keyboard's own animation, so jumping by a
  /// little each time reads as the keyboard pushing the form up.
  @override
  void didChangeMetrics() => _afterLayout(_keepFormInView);

  void _onFocusMoved() {
    if (!mounted || !_keyboardIsUp) return;
    _afterLayout(() => _keepFormInView(animate: true));
  }

  void _afterLayout(VoidCallback action) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scroll.hasClients) action();
    });
  }

  void _keepFormInView({bool animate = false}) {
    final form = _formKey.currentContext?.findRenderObject();
    if (form is! RenderBox || !form.attached || !form.hasSize) return;

    final viewport = RenderAbstractViewport.of(form);
    final position = _scroll.position;
    final field = _focusedField();

    // Enough to show the button, but never so much that the field being typed
    // in, or its label, goes off the top. On a short screen the field wins.
    final showButton = viewport.getOffsetToReveal(form, 1).offset + _margin;
    final limit = field == null
        // Nobody is typing, so the keyboard is leaving. Only ever settle back.
        ? position.pixels
        : viewport.getOffsetToReveal(field, 0).offset - _margin;
    final target = min(showButton, limit)
        .clamp(position.minScrollExtent, position.maxScrollExtent)
        .toDouble();

    if ((target - position.pixels).abs() < 0.5) return;
    if (animate) {
      _scroll.animateTo(
        target,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOutCubic,
      );
    } else {
      _scroll.jumpTo(target);
    }
  }

  /// The [AuthField] being typed in, label included, if it is one of ours.
  RenderObject? _focusedField() {
    final focused = FocusManager.instance.primaryFocus?.context;
    if (focused == null || !focused.mounted) return null;

    RenderObject? field;
    var isOurs = false;
    focused.visitAncestorElements((element) {
      if (element.widget is AuthField) field = element.renderObject;
      isOurs = element.widget.key == _formKey;
      return !isOurs;
    });
    return isOurs ? field : null;
  }

  @override
  Widget build(BuildContext context) {
    // The height the page has with the keyboard down. Measured from the screen
    // and its fixed margins, neither of which changes when the keyboard opens.
    final edges = MediaQuery.viewPaddingOf(context);
    final restingHeight = max(
      0.0,
      MediaQuery.sizeOf(context).height -
          edges.top -
          edges.bottom -
          kToolbarHeight,
    );

    return Scaffold(
      backgroundColor: Colors.black,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
        elevation: 0,
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back_ios_new_rounded, color: Colors.white),
          onPressed: widget.onBack ?? () => Navigator.pop(context),
        ),
      ),
      body: Stack(
        children: [
          const Positioned.fill(child: FitrybeBackground()),
          SafeArea(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
              child: SingleChildScrollView(
                controller: _scroll,
                physics: const ClampingScrollPhysics(),
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: restingHeight),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(22, 12, 22, 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _heading(),
                            const SizedBox(height: 24),
                            _card(),
                          ],
                        ),
                        if (widget.footer != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 12),
                            child: widget.footer,
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _heading() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          widget.eyebrow,
          style: GoogleFonts.anybody(
            fontSize: 14,
            fontWeight: FontWeight.bold,
            color: _accent,
            letterSpacing: 1.0,
          ),
        ),
        const SizedBox(height: 4),
        Text.rich(
          TextSpan(
            text: widget.title,
            style: GoogleFonts.anybody(
              fontSize: 38,
              fontWeight: FontWeight.bold,
              color: Colors.white,
              letterSpacing: -0.5,
              height: 1.1,
            ),
            children: [
              TextSpan(
                text: widget.titleAccent,
                style: const TextStyle(color: _accent),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Text(
          widget.subtitle,
          style: GoogleFonts.hankenGrotesk(
            color: const Color(0xFFA0A0A0),
            fontSize: 14.5,
            height: 1.35,
          ),
        ),
      ],
    );
  }

  /// The glass look without a live blur. What lies behind is already a soft
  /// glow, so blurring it changed nothing visible and had to be done again on
  /// every frame the page moved.
  Widget _card() {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Colors.white.withValues(alpha: 0.12),
            const Color(0xFF14141A).withValues(alpha: 0.45),
          ],
        ),
        borderRadius: BorderRadius.circular(26),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // An error message makes the form taller, which would push the
          // button back under the keyboard.
          NotificationListener<SizeChangedLayoutNotification>(
            onNotification: (_) {
              if (_keyboardIsUp) _afterLayout(_keepFormInView);
              return true;
            },
            child: SizeChangedLayoutNotifier(
              child: KeyedSubtree(key: _formKey, child: widget.form),
            ),
          ),
          ?widget.alternatives,
        ],
      ),
    );
  }
}

/// A labelled field that hands over to the next one, or submits.
class AuthField extends StatefulWidget {
  const AuthField({
    super.key,
    required this.label,
    required this.hint,
    required this.icon,
    required this.controller,
    required this.focusNode,
    required this.validator,
    this.next,
    this.onSubmit,
    this.isPassword = false,
    this.keyboardType,
    this.autofillHints,
    this.inputFormatters,
    this.maxLength,
    this.style,
  }) : assert(
          (next == null) != (onSubmit == null),
          'a field either leads to another or submits the form',
        );

  final String label;
  final String hint;
  final IconData icon;
  final TextEditingController controller;
  final FocusNode focusNode;
  final FormFieldValidator<String> validator;

  /// The field the keyboard's Next key goes to.
  ///
  /// Named rather than left to Flutter's own ordering, which counts the
  /// show-password button as the next stop and closes the keyboard on it.
  final FocusNode? next;

  /// What the keyboard's Done key does, on the last field.
  final VoidCallback? onSubmit;

  final bool isPassword;
  final TextInputType? keyboardType;
  final Iterable<String>? autofillHints;
  final List<TextInputFormatter>? inputFormatters;
  final int? maxLength;
  final TextStyle? style;

  @override
  State<AuthField> createState() => _AuthFieldState();
}

class _AuthFieldState extends State<AuthField> {
  late bool _obscured = widget.isPassword;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          widget.label,
          style: GoogleFonts.hankenGrotesk(
            color: const Color(0xFFE2E2E2),
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 6),
        TextFormField(
          controller: widget.controller,
          focusNode: widget.focusNode,
          keyboardType: widget.keyboardType,
          textInputAction: widget.next != null
              ? TextInputAction.next
              : TextInputAction.done,
          // Replaces the default, which drops the keyboard on Done before
          // anyone knows whether the form is complete.
          onEditingComplete: widget.next?.requestFocus ?? widget.onSubmit,
          autofillHints: widget.autofillHints,
          autocorrect: false,
          enableSuggestions: !widget.isPassword,
          obscureText: _obscured,
          inputFormatters: widget.inputFormatters,
          maxLength: widget.maxLength,
          // A message goes as soon as it is put right, and none appears while
          // someone is still typing for the first time.
          autovalidateMode: AutovalidateMode.onUserInteractionIfError,
          validator: widget.validator,
          style: widget.style ?? GoogleFonts.hankenGrotesk(color: Colors.white),
          decoration: buildAuthInputDecoration(
            hintText: widget.hint,
            prefixIcon: widget.icon,
            suffixIcon: widget.isPassword
                ? IconButton(
                    tooltip: _obscured ? 'Show password' : 'Hide password',
                    icon: Icon(
                      _obscured ? Icons.visibility_off : Icons.visibility,
                      color: const Color(0xFFA0A0A0),
                    ),
                    onPressed: () => setState(() => _obscured = !_obscured),
                  )
                : null,
          ).copyWith(counterText: ''),
        ),
      ],
    );
  }
}

/// The solid orange button that submits. Keeps its size and colour while it
/// waits, so pressing it does not look like it was switched off.
class AuthPrimaryButton extends StatelessWidget {
  const AuthPrimaryButton({
    super.key,
    required this.label,
    required this.isLoading,
    required this.onPressed,
  });

  final String label;
  final bool isLoading;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return ElevatedButton(
      onPressed: isLoading ? null : onPressed,
      style: ElevatedButton.styleFrom(
        backgroundColor: _accent,
        foregroundColor: Colors.white,
        disabledBackgroundColor: _accent.withValues(alpha: 0.7),
        minimumSize: const Size.fromHeight(52),
        padding: const EdgeInsets.symmetric(vertical: 14),
        shape: const StadiumBorder(),
      ),
      child: isLoading
          ? const SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(
                color: Colors.white,
                strokeWidth: 2.5,
              ),
            )
          : Text(
              label,
              style: GoogleFonts.hankenGrotesk(
                fontSize: 16,
                fontWeight: FontWeight.bold,
                color: Colors.white,
              ),
            ),
    );
  }
}

InputDecoration buildAuthInputDecoration({
  String? hintText,
  String? labelText,
  required IconData prefixIcon,
  Widget? suffixIcon,
}) {
  return InputDecoration(
    hintText: hintText,
    hintStyle: GoogleFonts.hankenGrotesk(
      color: const Color(0x66FFFFFF),
      fontSize: 14,
    ),
    labelText: labelText,
    labelStyle: GoogleFonts.hankenGrotesk(
      color: const Color(0x99FFFFFF),
      fontSize: 14.5,
    ),
    prefixIcon: Icon(prefixIcon, color: Colors.white70, size: 21),
    suffixIcon: suffixIcon,
    filled: true,
    fillColor: const Color(0xFF131317).withValues(alpha: 0.65),
    contentPadding: const EdgeInsets.symmetric(vertical: 14, horizontal: 18),
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(16),
      borderSide: BorderSide.none,
    ),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(16),
      borderSide: BorderSide.none,
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(16),
      borderSide: const BorderSide(color: _accent, width: 1.5),
    ),
    errorBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(16),
      borderSide: const BorderSide(color: Colors.redAccent, width: 1.0),
    ),
    focusedErrorBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(16),
      borderSide: const BorderSide(color: Colors.redAccent, width: 1.5),
    ),
  );
}
