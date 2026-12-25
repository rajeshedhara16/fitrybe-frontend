import 'package:flutter/foundation.dart';
import '../models/achievement_model.dart';
import 'api_service.dart';
import 'badge_progress.dart';

/// Overlays the athlete's real training data onto the static badge catalogue.
///
/// The backend only records *which* achievements are unlocked; the thresholds
/// and artwork live in [AchievementData]. This service computes progress from
/// the analytics endpoint, unlocks anything newly earned, and publishes the
/// merged list so the profile and achievements screens agree.
class AchievementService {
  static final AchievementService _instance = AchievementService._internal();
  factory AchievementService() => _instance;
  AchievementService._internal();

  final ValueNotifier<List<AchievementBadge>> badgesNotifier =
      ValueNotifier<List<AchievementBadge>>(_lockedCatalogue());

  List<AchievementBadge> get badges => badgesNotifier.value;

  int get unlockedCount => badges.where((b) => b.unlocked).length;
  int get totalCount => badges.length;

  bool _isSyncing = false;

  /// Every badge with no progress — the honest starting point for a new
  /// account, before the server tells us what has been earned.
  static List<AchievementBadge> _lockedCatalogue() => AchievementData.badges
      .toList();

  static const List<String> _months = [
    'January', 'February', 'March', 'April', 'May', 'June',
    'July', 'August', 'September', 'October', 'November', 'December',
  ];

  static String _formatDate(DateTime d) =>
      '${_months[d.month - 1]} ${d.day}, ${d.year}';

  Future<void> sync() async {
    if (_isSyncing) return;
    _isSyncing = true;
    try {
      final results = await Future.wait([
        ApiService.getAchievements(),
        ApiService.getAnalytics(),
        ApiService.getTrybes(mine: true),
        ApiService.getGoals(),
      ]);

      final achievements = results[0] as Map<String, dynamic>;
      final unlockedMap = achievements['unlockedMap'] as Map? ?? {};
      Map<String, dynamic> stats(String key) =>
          (achievements[key] as Map?)?.cast<String, dynamic>() ?? const {};
      final measured = BadgeProgress.measure(
        analytics: results[1] as Map<String, dynamic>,
        trybes: results[2] as List,
        goals: (results[3] as Map<String, dynamic>)['goals'] as List? ?? const [],
        challenges: stats('challengeStats'),
        groups: stats('groupStats'),
      );

      final merged = <AchievementBadge>[];
      final toUnlock = <String>[];

      for (final badge in AchievementData.badges) {
        final progress = measured[badge.id];

        final serverDate = unlockedMap[badge.id];
        final parsed = DateTime.tryParse('${serverDate ?? ''}');
        final earnedNow = progress != null && badge.meets(progress);

        if (parsed == null && earnedNow) {
          toUnlock.add(badge.id);
        }

        merged.add(badge.copyWith(
          cur: progress ?? 0,
          date: parsed != null
              ? _formatDate(parsed.toLocal())
              : (earnedNow ? _formatDate(DateTime.now()) : null),
          clearDate: parsed == null && !earnedNow,
        ));
      }

      badgesNotifier.value = merged;

      // Persist anything the athlete just earned so it survives a reload.
      for (final id in toUnlock) {
        await ApiService.unlockAchievement(id);
      }
    } catch (e) {
      debugPrint('AchievementService sync error: $e');
    } finally {
      _isSyncing = false;
    }
  }
}
