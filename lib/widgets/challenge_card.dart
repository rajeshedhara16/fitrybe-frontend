import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../models/challenge.dart';
import 'card_parts.dart';

/// One challenge in a list: what it is, how long is left, and either the
/// athlete's progress or a way in.
class ChallengeCard extends StatelessWidget {
  const ChallengeCard({
    super.key,
    required this.challenge,
    required this.onTap,
    this.onJoin,
    this.isJoining = false,
    this.showTrybe = true,
  });

  final Challenge challenge;
  final VoidCallback onTap;

  /// Null hides the Join button.
  final VoidCallback? onJoin;
  final bool isJoining;

  /// Off inside a Trybe, where naming it on every card says nothing.
  final bool showTrybe;

  static const Color _accent = Color(0xFFFF5722);

  @override
  Widget build(BuildContext context) {
    final entry = challenge.entry;
    final showProgress =
        entry != null && challenge.statusAt() != ChallengeStatus.upcoming;
    // The corner holds the way in, or how it went.
    final corner =
        !challenge.isJoined && onJoin != null ? _joinButton() : _chip();

    return Material(
      // The same surface as the cards around it: a Trybe's events, or the
      // darker Clique sessions.
      color: showTrybe
          ? const Color(0xFF1E1E22).withValues(alpha: 0.7)
          : const Color(0xFF1B1B1E),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: Colors.white.withValues(alpha: 0.06)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  CardIconTile(challenge.icon),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          challenge.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.hankenGrotesk(
                            color: Colors.white,
                            fontSize: 15.5,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '${challenge.goalText} · ${challenge.whenText()}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.hankenGrotesk(
                              color: Colors.white54, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                  if (corner != null) ...[const SizedBox(width: 10), corner],
                ],
              ),
              if (showProgress) ...[
                const SizedBox(height: 16),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      challenge.progressText(),
                      style: GoogleFonts.hankenGrotesk(
                        color: _accent,
                        fontSize: 12.5,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        challenge.paceText(),
                        textAlign: TextAlign.end,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.hankenGrotesk(
                          color: Colors.white54,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                ChallengeProgressBar(challenge: challenge),
              ],
              const SizedBox(height: 14),
              _footer(),
            ],
          ),
        ),
      ),
    );
  }

  /// Nothing while it is simply under way: the days left already say so.
  Widget? _chip() {
    if (challenge.isCompleted) {
      return const CardStatusChip('DONE', CardStatusChip.success,
          icon: Icons.check_rounded);
    }
    return switch (challenge.statusAt()) {
      ChallengeStatus.ended => const CardStatusChip('ENDED', Colors.white38),
      ChallengeStatus.upcoming when challenge.isJoined =>
        const CardStatusChip('JOINED', _accent, icon: Icons.check_rounded),
      _ => null,
    };
  }

  /// Who is in it, and the athlete's place.
  Widget _footer() {
    final people = challenge.participantCount;
    final trybe = challenge.trybeName;
    final rank = challenge.entry?.rank;
    return Row(
      children: [
        const Icon(Icons.group_rounded, color: Colors.white38, size: 15),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            [
              people == 0
                  ? 'Be the first to join'
                  : '$people ${people == 1 ? 'person' : 'people'}',
              if (challenge.isOfficial)
                'Fitrybe'
              else if (showTrybe && trybe != null)
                trybe,
            ].join(' · '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.hankenGrotesk(color: Colors.white54, fontSize: 12),
          ),
        ),
        if (rank != null) ...[
          const SizedBox(width: 10),
          const Icon(Icons.emoji_events_rounded, color: Colors.white38, size: 15),
          const SizedBox(width: 4),
          Text(
            '#$rank',
            style: GoogleFonts.hankenGrotesk(
              color: Colors.white70,
              fontSize: 12,
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
      ],
    );
  }

  Widget _joinButton() {
    return SizedBox(
      height: 34,
      child: ElevatedButton(
        onPressed: isJoining
            ? null
            : () {
                HapticFeedback.mediumImpact();
                onJoin!();
              },
        style: ElevatedButton.styleFrom(
          backgroundColor: _accent,
          disabledBackgroundColor: _accent.withValues(alpha: 0.5),
          foregroundColor: Colors.white,
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 20),
          shape: const StadiumBorder(),
        ),
        child: isJoining
            ? const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
              )
            : Text(
                'Join',
                style: GoogleFonts.hankenGrotesk(
                    fontSize: 12.5, fontWeight: FontWeight.bold),
              ),
      ),
    );
  }
}

/// The athlete's share of the target.
class ChallengeProgressBar extends StatelessWidget {
  const ChallengeProgressBar({super.key, required this.challenge, this.height = 6});

  final Challenge challenge;
  final double height;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(4),
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: challenge.progress()),
        duration: const Duration(milliseconds: 700),
        curve: Curves.easeOutCubic,
        builder: (_, value, _) => LinearProgressIndicator(
          value: value,
          minHeight: height,
          backgroundColor: Colors.white10,
          valueColor: const AlwaysStoppedAnimation<Color>(ChallengeCard._accent),
        ),
      ),
    );
  }
}
