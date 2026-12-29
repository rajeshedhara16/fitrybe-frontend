import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:purchases_flutter/purchases_flutter.dart';

import 'feature_flags.dart';

/// Someone's Fitrybe Pro subscription, as the store last reported it.
@immutable
class ProStatus {
  const ProStatus({
    required this.isActive,
    this.willRenew = false,
    this.isTrial = false,
    this.hasPaymentProblem = false,
    this.endsAt,
    this.manageUrl,
  });

  static const none = ProStatus(isActive: false);

  final bool isActive;
  final bool willRenew;
  final bool isTrial;

  /// The last payment failed. The store is still trying, with Pro on meanwhile.
  final bool hasPaymentProblem;

  /// When it renews, or ends if it will not.
  final DateTime? endsAt;

  /// Where the store it was bought from lets it be changed or cancelled.
  final String? manageUrl;
}

/// One way to pay, at the price the store charges in this person's country.
@immutable
class ProPlan {
  const ProPlan({
    required this.isYearly,
    required this.price,
    required this.amount,
    required this.currency,
    this.perMonth,
    this.trial,
    this.package,
  });

  final bool isYearly;

  /// Already written out in the local currency.
  final String price;
  final double amount;
  final String currency;

  /// What a yearly plan comes to each month.
  final String? perMonth;

  /// "7 days", if this person can still have a free trial.
  final String? trial;

  /// What the store calls it.
  final Object? package;

  /// How much a year costs less than twelve months, in whole percent. Null when
  /// there is nothing to boast of.
  static int? saving(ProPlan yearly, ProPlan monthly) {
    if (yearly.currency != monthly.currency || monthly.amount <= 0) return null;
    // Rounded down: never promise more than it is.
    final percent = ((1 - yearly.amount / (monthly.amount * 12)) * 100).floor();
    return percent > 0 ? percent : null;
  }
}

enum ProProblem {
  /// Closed by the person. Nothing to say about it.
  cancelled,

  /// Waiting on a parent, or on a payment made outside the app.
  pending,
  notAllowed,
  offline,

  /// The subscription belongs to another Fitrybe account.
  elsewhere,
  other,
}

class ProException implements Exception {
  const ProException(this.problem);

  final ProProblem problem;

  @override
  String toString() => 'ProException(${problem.name})';
}

/// Where subscriptions are sold. Everything is asked on behalf of one Fitrybe
/// account, so a subscription follows the account and not the phone.
abstract class ProStore {
  /// Fires when a subscription may have changed.
  Stream<void> get changes;

  Future<ProStatus> status(String userId);

  /// Throws [ProException], as do [buy] and [restore].
  Future<List<ProPlan>> plans(String userId);
  Future<ProStatus> buy(String userId, ProPlan plan);

  /// Finds a subscription this phone's store account already pays for.
  Future<ProStatus> restore(String userId);
}

/// The App Store and Google Play, by way of RevenueCat.
class RevenueCatStore implements ProStore {
  RevenueCatStore(this._apiKey);

  /// The entitlement's identifier in RevenueCat. The backend looks for the
  /// same one.
  static const entitlement = 'fitrybe_pro';

  /// Null where nothing can be sold: no key, or not a phone.
  static RevenueCatStore? forThisPhone() {
    if (kIsWeb) return null;
    final key = switch (defaultTargetPlatform) {
      TargetPlatform.iOS => FeatureFlags.revenueCatAppleKey,
      TargetPlatform.android => FeatureFlags.revenueCatGoogleKey,
      _ => '',
    };
    return key.isEmpty ? null : RevenueCatStore(key);
  }

  final String _apiKey;
  final StreamController<void> _changes = StreamController.broadcast();

  bool _isConfigured = false;
  String? _userId;
  Future<void> _signingIn = Future.value();

  @override
  Stream<void> get changes => _changes.stream;

  /// Makes sure what follows is about [userId], one sign-in at a time.
  Future<void> _as(String userId) {
    final before = _signingIn;
    return _signingIn = () async {
      try {
        await before;
      } catch (_) {
        // Whoever asked for that one has been told.
      }
      if (_userId == userId) return;
      if (_isConfigured) {
        await Purchases.logIn(userId);
      } else {
        await Purchases.configure(PurchasesConfiguration(_apiKey)
          ..appUserID = userId
          ..automaticDeviceIdentifierCollectionEnabled = false);
        _isConfigured = true;
        Purchases.addCustomerInfoUpdateListener((_) => _changes.add(null));
      }
      _userId = userId;
    }();
  }

  @override
  Future<ProStatus> status(String userId) => _guard(() async {
        await _as(userId);
        return read(await Purchases.getCustomerInfo());
      });

  @override
  Future<List<ProPlan>> plans(String userId) => _guard(() async {
        await _as(userId);
        final offering = (await Purchases.getOfferings()).current;
        final packages = [?offering?.annual, ?offering?.monthly];
        if (packages.isEmpty) throw const ProException(ProProblem.other);

        // Google only lists a trial to someone who can have it. Apple lists it
        // to everyone, so who can has to be asked.
        var canTry = const <String>{};
        if (defaultTargetPlatform == TargetPlatform.iOS) {
          final answers =
              await Purchases.checkTrialOrIntroductoryPriceEligibility(
                  [for (final p in packages) p.storeProduct.identifier]);
          canTry = {
            for (final e in answers.entries)
              if (e.value.status ==
                  IntroEligibilityStatus.introEligibilityStatusEligible)
                e.key,
          };
        }
        return [
          for (final p in packages)
            planOf(p, canTry: canTry.contains(p.storeProduct.identifier)),
        ];
      });

  @override
  Future<ProStatus> buy(String userId, ProPlan plan) => _guard(() async {
        await _as(userId);
        final result = await Purchases.purchase(
            PurchaseParams.package(plan.package! as Package));
        return read(result.customerInfo);
      });

  @override
  Future<ProStatus> restore(String userId) => _guard(() async {
        await _as(userId);
        return read(await Purchases.restorePurchases());
      });

  Future<T> _guard<T>(Future<T> Function() ask) async {
    try {
      return await ask();
    } on PlatformException catch (e) {
      final code = PurchasesErrorHelper.getErrorCode(e);
      debugPrint('RevenueCat: ${code.name} ${e.message}');
      throw ProException(problemFor(code));
    }
  }

  @visibleForTesting
  static ProProblem problemFor(PurchasesErrorCode code) => switch (code) {
        PurchasesErrorCode.purchaseCancelledError => ProProblem.cancelled,
        PurchasesErrorCode.paymentPendingError => ProProblem.pending,
        PurchasesErrorCode.purchaseNotAllowedError ||
        PurchasesErrorCode.insufficientPermissionsError =>
          ProProblem.notAllowed,
        PurchasesErrorCode.networkError ||
        PurchasesErrorCode.offlineConnectionError ||
        PurchasesErrorCode.productRequestTimeout =>
          ProProblem.offline,
        PurchasesErrorCode.receiptAlreadyInUseError ||
        PurchasesErrorCode.receiptInUseByOtherSubscriberError ||
        PurchasesErrorCode.purchaseBelongsToOtherUser =>
          ProProblem.elsewhere,
        _ => ProProblem.other,
      };

  @visibleForTesting
  static ProStatus read(CustomerInfo info) {
    final pro = info.entitlements.all[entitlement];
    if (pro == null ||
        !pro.isActive ||
        // Tampered with on the way here.
        pro.verification == VerificationResult.failed) {
      return ProStatus.none;
    }
    return ProStatus(
      isActive: true,
      willRenew: pro.willRenew,
      isTrial: pro.periodType == PeriodType.trial,
      hasPaymentProblem: pro.billingIssueDetectedAt != null,
      endsAt: DateTime.tryParse(pro.expirationDate ?? '')?.toLocal(),
      manageUrl: info.managementURL,
    );
  }

  @visibleForTesting
  static ProPlan planOf(Package package, {bool canTry = false}) {
    final product = package.storeProduct;
    final intro = product.introductoryPrice;
    final period = product.defaultOption?.freePhase?.billingPeriod;
    final isYearly = package.packageType == PackageType.annual;
    return ProPlan(
      isYearly: isYearly,
      price: product.priceString,
      amount: product.price,
      currency: product.currencyCode,
      perMonth: isYearly ? product.pricePerMonthString : null,
      trial: period != null
          ? _length(period.unit, period.value)
          : canTry && intro != null && intro.price == 0
              ? _length(
                  intro.periodUnit, intro.periodNumberOfUnits * intro.cycles)
              : null,
      package: package,
    );
  }

  static String? _length(PeriodUnit unit, int count) {
    if (count <= 0) return null;
    final (n, name) = switch (unit) {
      PeriodUnit.day => (count, 'day'),
      PeriodUnit.week => (count * 7, 'day'),
      PeriodUnit.month => (count, 'month'),
      PeriodUnit.year => (count, 'year'),
      PeriodUnit.unknown => (0, ''),
    };
    return n == 0 ? null : '$n $name${n == 1 ? '' : 's'}';
  }
}
