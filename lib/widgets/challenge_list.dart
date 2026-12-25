import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../models/challenge.dart';
import '../screens/challenge_detail_screen.dart';
import '../services/activity_events.dart';
import '../services/api_service.dart';
import '../services/challenge_service.dart';
import '../services/units.dart';
import 'challenge_card.dart';
import 'state_views.dart';

/// Challenges in sections: the athlete's own, ones to join, and finished ones.
///
/// Used by the Clique tab for everything, and by a Trybe for its own. Sits in
/// whatever is scrolling around it, and reloads itself when a workout is saved
/// or a challenge changes anywhere in the app.
class ChallengeList extends StatefulWidget {
  const ChallengeList({
    super.key,
    this.trybeId,
    this.canCreate = false,
    this.onCreate,
  });

  /// Only this Trybe's challenges.
  final String? trybeId;

  /// Whether the athlete runs this Trybe, which changes what an empty list says.
  final bool canCreate;
  final VoidCallback? onCreate;

  @override
  State<ChallengeList> createState() => ChallengeListState();
}

class ChallengeListState extends State<ChallengeList> {
  List<Challenge>? _challenges;
  String? _error;
  final Set<String> _joining = {};

  /// The newest load wins; an older reply arriving late is dropped.
  int _loadId = 0;

  @override
  void initState() {
    super.initState();
    ActivityEvents.changed.addListener(reload);
    ChallengeService.changed.addListener(reload);
    Units.notifier.addListener(_redraw);
    reload();
  }

  @override
  void dispose() {
    ActivityEvents.changed.removeListener(reload);
    ChallengeService.changed.removeListener(reload);
    Units.notifier.removeListener(_redraw);
    super.dispose();
  }

  void _redraw() {
    if (mounted) setState(() {});
  }

  Future<void> reload() async {
    final id = ++_loadId;
    try {
      final loaded = await ChallengeService.load(trybeId: widget.trybeId);
      if (!mounted || id != _loadId) return;
      setState(() {
        _challenges = loaded;
        _error = null;
      });
    } catch (e) {
      debugPrint('Challenges load error: $e');
      if (!mounted || id != _loadId) return;
      // With a list already on screen, a refresh that fails says nothing: what
      // is there is still the best there is.
      setState(() => _error = e is ApiException
          ? e.message
          : 'We could not load challenges. Check your connection.');
    }
  }

  void _retry() {
    setState(() => _error = null);
    reload();
  }

  void _open(Challenge challenge) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ChallengeDetailScreen(challengeId: challenge.id, initial: challenge),
      ),
    );
  }

  Future<void> _join(Challenge challenge) async {
    if (!_joining.add(challenge.id)) return;
    setState(() {});
    try {
      final result = await ChallengeService.join(challenge);
      if (!mounted) return;
      setState(() {
        _challenges = [
          for (final c in _challenges ?? const <Challenge>[])
            c.id == challenge.id ? result.challenge : c,
        ];
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
          backgroundColor: const Color(0xFF26262A),
          behavior: SnackBarBehavior.floating,
          content: Text(
            e is ApiException ? e.message : 'Could not join. Check your connection.',
            style: GoogleFonts.hankenGrotesk(color: Colors.white),
          ),
        ));
    } finally {
      _joining.remove(challenge.id);
      if (mounted) setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final all = _challenges;
    if (all == null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 40),
        child: _error == null
            ? const LoadingStateView()
            : ErrorStateView(message: _error!, onRetry: _retry),
      );
    }

    final now = DateTime.now();
    final inTrybe = widget.trybeId != null;
    bool ended(Challenge c) => c.statusAt(now) == ChallengeStatus.ended;
    int soonestFirst(Challenge a, Challenge b) {
      final byStatus = a.statusAt(now).index.compareTo(b.statusAt(now).index);
      // Running before upcoming.
      if (byStatus != 0) return -byStatus;
      return a.statusAt(now) == ChallengeStatus.upcoming
          ? a.startsOn.compareTo(b.startsOn)
          : a.endsOn.compareTo(b.endsOn);
    }

    final yours = all.where((c) => !ended(c) && c.isJoined).toList()..sort(soonestFirst);
    final open = all.where((c) => !ended(c) && !c.isJoined).toList()..sort(soonestFirst);
    final official = open.where((c) => c.isOfficial).toList();
    final trybes = open.where((c) => !c.isOfficial).toList();
    // Outside its Trybe, a finished challenge the athlete sat out is not theirs.
    final finished = all.where((c) => ended(c) && (inTrybe || c.isJoined)).toList()
      ..sort((a, b) => b.endsOn.compareTo(a.endsOn));

    if (yours.isEmpty && open.isEmpty && finished.isEmpty) {
      return EmptyStateView(
        padding: const EdgeInsets.symmetric(vertical: 40),
        icon: Icons.emoji_events_rounded,
        title: 'No challenges yet',
        message: !inTrybe
            ? 'New challenges come out every month. Check back soon.'
            : widget.canCreate
                ? 'Set a goal for everyone to chase together. Members get a notification and can join.'
                : 'The creator and captains can start challenges here.',
        actionLabel: widget.canCreate ? 'Start a challenge' : null,
        onAction: widget.canCreate ? widget.onCreate : null,
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ..._section('YOUR CHALLENGES', yours),
        ..._section(inTrybe ? 'OPEN TO JOIN' : 'FROM YOUR TRYBES', trybes),
        ..._section('OFFICIAL', official),
        ..._section('FINISHED', finished),
      ],
    );
  }

  List<Widget> _section(String heading, List<Challenge> challenges) {
    if (challenges.isEmpty) return const [];
    return [
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Text(
          heading,
          style: GoogleFonts.hankenGrotesk(
            color: Colors.white38,
            fontSize: 10.5,
            fontWeight: FontWeight.bold,
            letterSpacing: 1.2,
          ),
        ),
      ),
      for (final challenge in challenges)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: ChallengeCard(
            key: ValueKey(challenge.id),
            challenge: challenge,
            showTrybe: widget.trybeId == null,
            isJoining: _joining.contains(challenge.id),
            onTap: () => _open(challenge),
            onJoin: challenge.canJoin &&
                    !challenge.isJoined &&
                    challenge.statusAt() != ChallengeStatus.ended
                ? () => _join(challenge)
                : null,
          ),
        ),
      const SizedBox(height: 14),
    ];
  }
}
