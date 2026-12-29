import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../services/pro_service.dart';
import '../services/pro_store.dart';
import '../services/when_format.dart';
import 'about_screen.dart';

/// Fitrybe Pro: what it adds and what it costs, or, for someone who has it, how
/// it stands.
///
/// Every price comes from the App Store or Google Play in the person's own
/// currency. None is written here.
class SubscriptionScreen extends StatefulWidget {
  const SubscriptionScreen({super.key});

  @override
  State<SubscriptionScreen> createState() => _SubscriptionScreenState();
}

class _SubscriptionScreenState extends State<SubscriptionScreen> {
  static const Color _accent = Color(0xFFFF5722);

  final ProService _pro = ProService();

  List<ProPlan>? _plans;
  ProPlan? _chosen;
  bool _didFail = false;

  /// Which button is at work, if any.
  String? _busy;

  static bool get _isApple => defaultTargetPlatform == TargetPlatform.iOS;
  static String get _storeName => _isApple ? 'App Store' : 'Google Play';

  @override
  void initState() {
    super.initState();
    _pro.addListener(_onPro);
    _pro.refresh();
    _loadPlans();
  }

  @override
  void dispose() {
    _pro.removeListener(_onPro);
    super.dispose();
  }

  void _onPro() {
    if (mounted) setState(() {});
  }

  Future<void> _loadPlans() async {
    if (_didFail) setState(() => _didFail = false);
    try {
      final plans = await _pro.plans();
      if (!mounted) return;
      setState(() {
        _plans = plans;
        _chosen = plans.first;
      });
    } catch (e) {
      debugPrint('Pro plans could not be loaded: $e');
      if (mounted) setState(() => _didFail = true);
    }
  }

  Future<void> _run(String button, Future<void> Function() action) async {
    if (_busy != null) return;
    HapticFeedback.mediumImpact();
    setState(() => _busy = button);
    try {
      await action();
    } on ProException catch (e) {
      final message = _wordsFor(e.problem);
      if (message != null) _say(message);
    } catch (e) {
      debugPrint('Pro: $e');
      _say(_wordsFor(ProProblem.other)!);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _buy() => _run('buy', () async {
        if (await _pro.buy(_chosen!)) {
          _finish('Welcome to Fitrybe Pro');
        } else {
          _say('Your purchase went through, but Pro is not on yet. '
              'Tap Restore in a minute.');
        }
      });

  Future<void> _restore() => _run('restore', () async {
        if (await _pro.restore()) {
          _finish('Fitrybe Pro is back on');
        } else {
          _say('No subscription found on this $_storeName account.');
        }
      });

  Future<void> _manage() async {
    HapticFeedback.lightImpact();
    await AboutScreen.openLink(
      context,
      _pro.status?.manageUrl ??
          (_isApple
              ? 'https://apps.apple.com/account/subscriptions'
              : 'https://play.google.com/store/account/subscriptions'),
    );
  }

  String? _wordsFor(ProProblem problem) => switch (problem) {
        ProProblem.cancelled => null,
        ProProblem.pending =>
          'Waiting for approval. Pro turns on by itself once it is approved.',
        ProProblem.notAllowed => 'Purchases are turned off on this phone.',
        ProProblem.offline =>
          "Can't reach the $_storeName. Check your connection and try again.",
        ProProblem.elsewhere =>
          'This $_storeName account already pays for Pro on another Fitrybe '
              'account. Log in to that one to use it.',
        ProProblem.other => 'Something went wrong. You can try again.',
      };

  void _finish(String message) {
    _say(message);
    if (mounted) Navigator.pop(context);
  }

  void _say(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        backgroundColor: const Color(0xFF1F1F22),
        content: Text(
          message,
          style: GoogleFonts.hankenGrotesk(color: Colors.white),
        ),
      ));
  }

  // ── Build ────────────────────────────────────────────────────────────────

  static TextStyle _text(double size, Color color,
          [FontWeight weight = FontWeight.w500]) =>
      GoogleFonts.hankenGrotesk(
          fontSize: size, color: color, fontWeight: weight, height: 1.35);

  @override
  Widget build(BuildContext context) {
    final status = _pro.status;
    final isPro = _pro.isPro;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        elevation: 0,
        scrolledUnderElevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.close_rounded, color: Colors.white),
          tooltip: 'Close',
          onPressed: () => Navigator.pop(context),
        ),
        actions: [
          if (!isPro)
            TextButton(
              onPressed: _busy == null ? _restore : null,
              child: _busy == 'restore'
                  ? _spinner(Colors.white54)
                  : Text('Restore',
                      style: _text(14, Colors.white70, FontWeight.w600)),
            ),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
                children: [
                  Text('Fitrybe Pro',
                      style: _text(32, Colors.white, FontWeight.w800)),
                  const SizedBox(height: 4),
                  Text(
                    isPro ? _standing(status!) : 'Get more from every workout.',
                    style: _text(15, Colors.white60),
                  ),
                  const SizedBox(height: 22),
                  _feature(
                    Icons.insights_rounded,
                    'Insights',
                    'Trends in your training, sleep and heart rate',
                  ),
                  _feature(
                    Icons.calendar_month_rounded,
                    'Full history',
                    'Two years back, not just ${ProService.freeMonths} months',
                  ),
                  _feature(
                    Icons.ios_share_rounded,
                    'More share designs',
                    'Two extra looks for your images',
                  ),
                  if (!isPro) _buildPlans(),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 8),
              child: isPro ? _buildManage() : _buildBuy(),
            ),
          ],
        ),
      ),
    );
  }

  /// "Renews on 5 Jan 2027."
  String _standing(ProStatus status) {
    if (status.hasPaymentProblem) {
      return 'Your last payment failed. Update how you pay to keep Pro.';
    }
    final ends = status.endsAt;
    if (ends == null) return 'Active';
    final on = '${ends.day} ${WhenFormat.month(ends)} ${ends.year}';
    if (!status.willRenew) return 'Yours until $on. It will not renew.';
    return status.isTrial ? 'Free until $on, then it renews.' : 'Renews on $on.';
  }

  Widget _feature(IconData icon, String title, String detail) => Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: _accent, size: 24),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: _text(16, Colors.white, FontWeight.w700)),
                  const SizedBox(height: 2),
                  Text(detail, style: _text(13.5, Colors.white60)),
                ],
              ),
            ),
          ],
        ),
      );

  Widget _buildPlans() {
    final plans = _plans;
    if (_didFail) {
      return Column(
        children: [
          Text("Couldn't load the plans.", style: _text(14, Colors.white60)),
          TextButton(
            onPressed: () {
              HapticFeedback.selectionClick();
              _loadPlans();
            },
            child: Text('Try again', style: _text(14, _accent, FontWeight.w700)),
          ),
        ],
      );
    }
    if (plans == null) {
      return SizedBox(
        height: 148,
        child: Center(child: _spinner(Colors.white38)),
      );
    }
    final yearly = plans.where((p) => p.isYearly).firstOrNull;
    final monthly = plans.where((p) => !p.isYearly).firstOrNull;
    final saving = yearly == null || monthly == null
        ? null
        : ProPlan.saving(yearly, monthly);
    return Column(
      children: [
        for (final p in plans)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: _plan(p, p.isYearly ? saving : null),
          ),
      ],
    );
  }

  Widget _plan(ProPlan plan, int? saving) {
    final isChosen = identical(plan, _chosen);
    final notes = [
      if (plan.trial != null) '${plan.trial} free',
      if (saving != null) 'Save $saving%',
    ];
    return Semantics(
      button: true,
      selected: isChosen,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _busy != null
            ? null
            : () {
                HapticFeedback.selectionClick();
                setState(() => _chosen = plan);
              },
        child: Container(
          constraints: const BoxConstraints(minHeight: 66),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: isChosen ? _accent : Colors.white24,
              width: isChosen ? 2 : 1,
            ),
          ),
          // The price takes what it needs, up to a little over half.
          child: LayoutBuilder(
            builder: (context, box) => Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(plan.isYearly ? 'Yearly' : 'Monthly',
                          style: _text(16, Colors.white, FontWeight.w700)),
                      if (notes.isNotEmpty)
                        Text(notes.join(' · '),
                            style: _text(13, _accent, FontWeight.w600)),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: box.maxWidth * 0.55),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          '${plan.price} / ${plan.isYearly ? 'year' : 'month'}',
                          maxLines: 1,
                          style: _text(16, Colors.white, FontWeight.w700),
                        ),
                      ),
                      if (plan.perMonth != null)
                        Text('${plan.perMonth} a month',
                            textAlign: TextAlign.end,
                            style: _text(12.5, Colors.white54)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBuy() {
    final plan = _chosen;
    final trial = plan?.trial;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _bigButton(
          trial == null ? 'Subscribe' : 'Start $trial free',
          onPressed: plan == null || _busy != null ? null : _buy,
          isBusy: _busy == 'buy',
        ),
        const SizedBox(height: 8),
        if (plan != null)
          Text(
            '${trial == null ? '' : '$trial free, then '}${plan.price} a '
            '${plan.isYearly ? 'year' : 'month'}. Renews until you cancel in '
            '${_isApple ? 'the App Store' : 'Google Play'}.',
            textAlign: TextAlign.center,
            style: _text(12, Colors.white54),
          ),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _link('Terms', AboutScreen.termsUrl),
            _link('Privacy', AboutScreen.privacyPolicyUrl),
          ],
        ),
      ],
    );
  }

  Widget _buildManage() => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: _bigButton('Manage subscription', onPressed: _manage),
      );

  Widget _link(String label, String url) => TextButton(
        onPressed: () => AboutScreen.openLink(context, url),
        style: TextButton.styleFrom(minimumSize: const Size(56, 40)),
        child: Text(label, style: _text(12, Colors.white54, FontWeight.w600)),
      );

  Widget _bigButton(String label,
          {VoidCallback? onPressed, bool isBusy = false}) =>
      SizedBox(
        width: double.infinity,
        height: 54,
        child: TextButton(
          onPressed: onPressed,
          style: TextButton.styleFrom(
            backgroundColor: _accent,
            disabledBackgroundColor: _accent.withValues(alpha: 0.3),
            foregroundColor: Colors.white,
            disabledForegroundColor: Colors.white54,
            shape: const StadiumBorder(),
          ),
          child: isBusy
              ? _spinner(Colors.white)
              : FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    style: GoogleFonts.hankenGrotesk(
                        fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                ),
        ),
      );

  static Widget _spinner(Color color) => SizedBox.square(
        dimension: 18,
        child: CircularProgressIndicator(strokeWidth: 2, color: color),
      );
}
