import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../models/record_activities.dart';

/// Asks which activity to record. Null when the sheet is closed without
/// choosing.
Future<String?> showActivityPicker(
  BuildContext context, {
  required List<String> recent,
}) =>
    showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _ActivityPicker(recent: recent),
    );

class _ActivityPicker extends StatefulWidget {
  const _ActivityPicker({required this.recent});

  final List<String> recent;

  @override
  State<_ActivityPicker> createState() => _ActivityPickerState();
}

class _ActivityPickerState extends State<_ActivityPicker> {
  final TextEditingController _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final query = _search.text.trim().toLowerCase();
    bool matches(RecordActivity a) => a.name.toLowerCase().contains(query);

    // Recent ones are listed again below, so a search shows each match once.
    final recent = query.isEmpty
        ? [for (final name in widget.recent) ?recordActivityNamed(name)]
        : const <RecordActivity>[];
    final distance = recordActivitiesBy(distance: true).where(matches).toList();
    final time = recordActivitiesBy(distance: false).where(matches).toList();
    final nothing = distance.isEmpty && time.isEmpty;

    return Container(
      height: MediaQuery.sizeOf(context).height * 0.88,
      decoration: const BoxDecoration(
        color: Color(0xFF1B1B1E),
        borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Column(
        children: [
          const SizedBox(height: 12),
          Container(
            width: 48,
            height: 5,
            decoration: BoxDecoration(
              color: Colors.white24,
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Select Activity',
                  style: GoogleFonts.hankenGrotesk(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              IconButton(
                onPressed: () => Navigator.pop(context),
                style: IconButton.styleFrom(
                  backgroundColor: const Color(0xFF2C2C30),
                ),
                icon: const Icon(Icons.close, color: Colors.white70, size: 18),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Container(
            height: 46,
            decoration: BoxDecoration(
              color: const Color(0xFF2A2A2D),
              borderRadius: BorderRadius.circular(12),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(
              children: [
                const Icon(Icons.search, color: Colors.white38, size: 20),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _search,
                    onChanged: (_) => setState(() {}),
                    style: GoogleFonts.hankenGrotesk(
                        color: Colors.white, fontSize: 14),
                    decoration: InputDecoration(
                      hintText: 'Search activities...',
                      hintStyle: GoogleFonts.hankenGrotesk(
                          color: Colors.white38, fontSize: 14),
                      border: InputBorder.none,
                      isDense: true,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: ListView(
              physics: const BouncingScrollPhysics(),
              padding: EdgeInsets.only(
                bottom: 40 + MediaQuery.viewInsetsOf(context).bottom,
              ),
              children: [
                ..._section('RECENT', recent),
                ..._section('TIME AND DISTANCE', distance),
                ..._section('TIME ONLY', time),
                if (nothing)
                  Padding(
                    padding: const EdgeInsets.only(top: 40),
                    child: Text(
                      'No activity called "${_search.text.trim()}"',
                      textAlign: TextAlign.center,
                      style: GoogleFonts.hankenGrotesk(
                          color: Colors.white38, fontSize: 14),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _section(String label, List<RecordActivity> activities) => [
        if (activities.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.only(top: 20, bottom: 10),
            child: Text(
              label,
              style: GoogleFonts.hankenGrotesk(
                color: Colors.white54,
                fontSize: 11,
                fontWeight: FontWeight.bold,
                letterSpacing: 0.8,
              ),
            ),
          ),
          for (final a in activities)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(a.icon, color: const Color(0xFFFF5722), size: 22),
              title: Text(
                a.name,
                style: GoogleFonts.hankenGrotesk(
                  color: Colors.white,
                  fontSize: 14.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              trailing: const Icon(Icons.chevron_right_rounded,
                  color: Colors.white24, size: 20),
              onTap: () {
                HapticFeedback.lightImpact();
                Navigator.pop(context, a.name);
              },
            ),
        ],
      ];
}
