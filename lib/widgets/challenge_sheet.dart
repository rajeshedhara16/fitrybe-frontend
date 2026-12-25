import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../models/challenge.dart';
import '../services/api_service.dart';
import '../services/challenge_service.dart';
import '../services/units.dart';
import '../services/when_format.dart';

/// Starting a Trybe challenge, or renaming one that is already running.
///
/// The goal and dates cannot be edited: people joined on those terms.
class ChallengeSheet extends StatefulWidget {
  const ChallengeSheet._({this.trybeId, this.challenge});

  final String? trybeId;
  final Challenge? challenge;

  /// Returns the new challenge, or null if the sheet was dismissed.
  static Future<Challenge?> create(BuildContext context, {required String trybeId}) =>
      _show(context, ChallengeSheet._(trybeId: trybeId));

  /// Returns the changed challenge, or null if the sheet was dismissed.
  static Future<Challenge?> edit(BuildContext context, {required Challenge challenge}) =>
      _show(context, ChallengeSheet._(challenge: challenge));

  static Future<Challenge?> _show(BuildContext context, ChallengeSheet sheet) {
    return showModalBottomSheet<Challenge>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF1B1B1E),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => sheet,
    );
  }

  /// The longest a challenge can run. Matches the server's limit.
  static const int maxDays = 92;

  /// Turns what was typed into the challenge's own unit, or says what is wrong
  /// with it. Same limits as the server, said before the round trip.
  static ({int? target, String? error}) readTarget(
    String text, {
    required ChallengeMetric metric,
    required int days,
  }) {
    // "1,000" is a thousand; "7,5" is seven and a half.
    final typed = text.trim();
    final cleaned = RegExp(r'^\d{1,3}(,\d{3})+$').hasMatch(typed)
        ? typed.replaceAll(',', '')
        : typed.replaceAll(',', '.');
    final value = double.tryParse(cleaned);
    ({int? target, String? error}) wrong(String error) => (target: null, error: error);
    if (value == null || !value.isFinite || value <= 0) {
      return wrong('Enter a goal above zero.');
    }
    if (metric == ChallengeMetric.distance) {
      final metres = (Units.toKm(value) * 1000).round();
      if (metres < 100 || metres > 10000 * 1000) {
        return wrong('Pick a distance between ${Units.distanceKm(0.1, decimals: 1)} and '
            '${Units.distanceKm(10000, decimals: 0)}.');
      }
      return (target: metres, error: null);
    }
    if (value != value.roundToDouble()) return wrong('Enter a whole number.');
    final whole = value.toInt();
    switch (metric) {
      case ChallengeMetric.activeTime:
        if (whole > days * 24 * 60) return wrong('That is more time than the challenge has.');
        return (target: whole * 60, error: null);
      case ChallengeMetric.workouts:
        if (whole > 1000) return wrong('Pick 1,000 workouts or fewer.');
        return (target: whole, error: null);
      case ChallengeMetric.streak:
        if (whole < 2) return wrong('A streak needs at least 2 days.');
        if (whole > days) {
          return wrong('A $whole-day streak does not fit in $days ${days == 1 ? 'day' : 'days'}.');
        }
        return (target: whole, error: null);
      case ChallengeMetric.distance:
        return wrong('Enter a goal.');
    }
  }

  @override
  State<ChallengeSheet> createState() => _ChallengeSheetState();
}

class _ChallengeSheetState extends State<ChallengeSheet> {
  static const Color _accent = Color(0xFFFF5722);
  static const Color _fieldBg = Color(0xFF26262A);

  late final TextEditingController _title;
  late final TextEditingController _description;
  late final TextEditingController _target;

  ChallengeMetric _metric = ChallengeMetric.distance;
  String? _activity = 'Running';
  late DateTime _start;
  late DateTime _end;

  bool _saving = false;
  String? _error;

  bool get _isEdit => widget.challenge != null;

  @override
  void initState() {
    super.initState();
    _title = TextEditingController(text: widget.challenge?.title ?? '');
    _description = TextEditingController(text: widget.challenge?.description ?? '');
    _target = TextEditingController(text: _suggestedTarget(_metric));
    // The name hint follows the goal as it is typed.
    _target.addListener(_redraw);
    final now = DateTime.now();
    _start = DateTime(now.year, now.month, now.day);
    _end = _plusDays(_start, 29);
  }

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    _target.dispose();
    super.dispose();
  }

  void _redraw() {
    if (mounted) setState(() {});
  }

  /// Calendar days, so a clock change cannot shift the date.
  static DateTime _plusDays(DateTime d, int days) => DateTime(d.year, d.month, d.day + days);

  int get _days =>
      DateTime.utc(_end.year, _end.month, _end.day)
          .difference(DateTime.utc(_start.year, _start.month, _start.day))
          .inDays +
      1;

  static String _suggestedTarget(ChallengeMetric metric) => switch (metric) {
        ChallengeMetric.distance => Units.isImperial ? '30' : '50',
        ChallengeMetric.activeTime => '600',
        ChallengeMetric.workouts => '12',
        ChallengeMetric.streak => '7',
      };

  String get _targetUnit => switch (_metric) {
        ChallengeMetric.distance => Units.distanceUnit,
        ChallengeMetric.activeTime => 'minutes',
        ChallengeMetric.workouts => 'workouts',
        ChallengeMetric.streak => 'days in a row',
      };

  /// "Run 50 km", which is also the name if none is given.
  String? get _goalName {
    final target =
        ChallengeSheet.readTarget(_target.text, metric: _metric, days: _days).target;
    if (target == null) return null;
    return Challenge(
      id: '',
      title: '',
      metric: _metric,
      activityType: _activity,
      target: target,
      startsOn: _start,
      endsOn: _end,
    ).goalText;
  }

  void _pickMetric(ChallengeMetric metric) {
    if (metric == _metric) return;
    setState(() {
      // A goal typed for one kind means nothing for another.
      _target.text = _suggestedTarget(metric);
      _metric = metric;
      _error = null;
      final hasDistance =
          challengeActivities.any((a) => a.name == _activity && a.hasDistance);
      if (metric == ChallengeMetric.distance && _activity != null && !hasDistance) {
        _activity = null;
      }
    });
  }

  Widget _pickerTheme(BuildContext context, Widget? child) => Theme(
        data: ThemeData.dark().copyWith(
          colorScheme: const ColorScheme.dark(
            primary: _accent,
            onPrimary: Colors.white,
            surface: Color(0xFF1E1E22),
          ),
        ),
        child: child!,
      );

  Future<void> _pickStart() async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final picked = await showDatePicker(
      context: context,
      initialDate: _start.isBefore(today) ? today : _start,
      firstDate: today,
      lastDate: _plusDays(today, 180),
      builder: _pickerTheme,
    );
    if (picked == null || !mounted) return;
    setState(() {
      // Moving the start keeps the length.
      final length = _days;
      _start = DateTime(picked.year, picked.month, picked.day);
      _end = _plusDays(_start, length - 1);
    });
  }

  Future<void> _pickEnd() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _end,
      firstDate: _start,
      lastDate: _plusDays(_start, ChallengeSheet.maxDays - 1),
      builder: _pickerTheme,
    );
    if (picked == null || !mounted) return;
    setState(() => _end = DateTime(picked.year, picked.month, picked.day));
  }

  Future<void> _save() async {
    if (_saving) return;
    final typed = _title.text.trim();
    int? target;
    if (_isEdit) {
      if (typed.isEmpty) {
        setState(() => _error = 'Give the challenge a name.');
        return;
      }
    } else {
      final read = ChallengeSheet.readTarget(_target.text, metric: _metric, days: _days);
      if (read.target == null) {
        setState(() => _error = read.error);
        return;
      }
      target = read.target;
    }

    HapticFeedback.mediumImpact();
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final description = _description.text.trim();
      final saved = _isEdit
          ? await ChallengeService.update(widget.challenge!.id,
              title: typed, description: description)
          : await ChallengeService.create(
              trybeId: widget.trybeId!,
              title: typed.isEmpty ? _goalName! : typed,
              description: description.isEmpty ? null : description,
              metric: _metric,
              activityType: _activity,
              target: target!,
              startsOn: _start,
              endsOn: _end,
            );
      if (mounted) Navigator.pop(context, saved);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e is ApiException
            ? e.message
            : 'Could not save the challenge. Check your connection and try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.88),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _header(),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                  physics: const BouncingScrollPhysics(),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (!_isEdit) ..._goalFields(),
                      _label('NAME'),
                      _field(
                        _title,
                        hint: _isEdit ? 'Name' : (_goalName ?? 'Name'),
                        maxLength: 60,
                      ),
                      const SizedBox(height: 16),
                      _label('DETAILS'),
                      _field(
                        _description,
                        hint: 'What it is for, or what the winner gets (optional)',
                        maxLength: 500,
                        lines: 3,
                      ),
                    ],
                  ),
                ),
              ),
              _footer(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.white24,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            _isEdit ? 'Edit challenge' : 'New challenge',
            style: GoogleFonts.hankenGrotesk(
                color: Colors.white, fontSize: 19, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 4),
          Text(
            _isEdit
                ? 'The goal and dates stay as they are, so it is fair to everyone who joined.'
                : 'Members get a notification, and you are in it from the start.',
            style: GoogleFonts.hankenGrotesk(color: Colors.white38, fontSize: 12.5),
          ),
        ],
      ),
    );
  }

  List<Widget> _goalFields() {
    final activities = [
      for (final a in challengeActivities)
        if (_metric != ChallengeMetric.distance || a.hasDistance) a,
    ];
    return [
      _label('MEASURED BY'),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final metric in ChallengeMetric.values)
            _chip(
              label: metric.label,
              icon: metric.icon,
              selected: _metric == metric,
              onTap: () => _pickMetric(metric),
            ),
        ],
      ),
      const SizedBox(height: 16),
      _label('GOAL'),
      _field(
        _target,
        hint: 'Goal',
        maxLength: 7,
        suffix: _targetUnit,
        keyboardType: TextInputType.numberWithOptions(
            decimal: _metric == ChallengeMetric.distance),
        formatters: [
          FilteringTextInputFormatter.allow(
              RegExp(_metric == ChallengeMetric.distance ? r'[0-9.,]' : r'[0-9]')),
        ],
      ),
      const SizedBox(height: 16),
      _label('ACTIVITY'),
      SizedBox(
        height: 38,
        child: ListView(
          scrollDirection: Axis.horizontal,
          physics: const BouncingScrollPhysics(),
          children: [
            _chip(
              label: 'Any',
              selected: _activity == null,
              onTap: () => setState(() => _activity = null),
            ),
            for (final activity in activities) ...[
              const SizedBox(width: 8),
              _chip(
                label: activity.name,
                icon: activity.icon,
                selected: _activity == activity.name,
                onTap: () => setState(() => _activity = activity.name),
              ),
            ],
          ],
        ),
      ),
      const SizedBox(height: 16),
      _label('FROM AND TO'),
      Row(
        children: [
          Expanded(child: _pill(text: WhenFormat.day(_start), onTap: _pickStart)),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 8),
            child: Icon(Icons.arrow_forward_rounded, color: Colors.white38, size: 18),
          ),
          Expanded(child: _pill(text: WhenFormat.day(_end), onTap: _pickEnd)),
        ],
      ),
      const SizedBox(height: 10),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final (days, label) in const [(7, '1 week'), (14, '2 weeks'), (30, '30 days'), (60, '60 days')])
            _chip(
              label: label,
              selected: _days == days,
              onTap: () => setState(() => _end = _plusDays(_start, days - 1)),
            ),
        ],
      ),
      const SizedBox(height: 16),
    ];
  }

  Widget _footer() {
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 14),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: Colors.white.withValues(alpha: 0.07))),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                _error!,
                textAlign: TextAlign.center,
                style: GoogleFonts.hankenGrotesk(
                    color: Colors.redAccent, fontSize: 13, fontWeight: FontWeight.w600),
              ),
            ),
          SizedBox(
            width: double.infinity,
            height: 52,
            child: ElevatedButton(
              onPressed: _saving ? null : _save,
              style: ElevatedButton.styleFrom(
                backgroundColor: _accent,
                disabledBackgroundColor: _accent.withValues(alpha: 0.5),
                foregroundColor: Colors.white,
                // The theme's own padding leaves too little height for the text.
                padding: EdgeInsets.zero,
                elevation: 0,
                shape: const StadiumBorder(),
              ),
              child: _saving
                  ? const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white),
                    )
                  : Text(
                      _isEdit ? 'Save changes' : 'Start challenge',
                      style: GoogleFonts.hankenGrotesk(
                          fontWeight: FontWeight.bold, fontSize: 15),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _label(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(
          text,
          style: GoogleFonts.hankenGrotesk(
            color: Colors.white54,
            fontSize: 11,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.1,
          ),
        ),
      );

  Widget _field(
    TextEditingController controller, {
    required String hint,
    required int maxLength,
    int lines = 1,
    String? suffix,
    TextInputType? keyboardType,
    List<TextInputFormatter>? formatters,
  }) {
    return TextField(
      controller: controller,
      maxLength: maxLength,
      minLines: lines,
      maxLines: lines,
      keyboardType: keyboardType,
      inputFormatters: formatters,
      textCapitalization: TextCapitalization.sentences,
      style: GoogleFonts.hankenGrotesk(color: Colors.white, fontSize: 14),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: GoogleFonts.hankenGrotesk(color: Colors.white30, fontSize: 13.5),
        suffixText: suffix,
        suffixStyle: GoogleFonts.hankenGrotesk(color: Colors.white54, fontSize: 13.5),
        counterText: '',
        filled: true,
        fillColor: _fieldBg,
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide.none,
        ),
      ),
    );
  }

  Widget _pill({required String text, required VoidCallback onTap}) {
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        FocusScope.of(context).unfocus();
        onTap();
      },
      child: Container(
        height: 46,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          color: _fieldBg,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          children: [
            const Icon(Icons.calendar_today_rounded, color: _accent, size: 16),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.hankenGrotesk(
                    color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _chip({
    required String label,
    required bool selected,
    required VoidCallback onTap,
    IconData? icon,
  }) {
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? _accent.withValues(alpha: 0.15) : _fieldBg,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: selected ? _accent : Colors.transparent),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 15, color: selected ? _accent : Colors.white54),
              const SizedBox(width: 6),
            ],
            Text(
              label,
              style: GoogleFonts.hankenGrotesk(
                color: selected ? Colors.white : Colors.white70,
                fontSize: 12.5,
                fontWeight: selected ? FontWeight.bold : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
