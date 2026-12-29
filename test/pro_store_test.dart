import 'package:fitrybe/services/pro_store.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:purchases_flutter/purchases_flutter.dart';

Map<String, dynamic> _entitlement({
  bool isActive = true,
  bool willRenew = true,
  String period = 'NORMAL',
  String? problem,
  String verification = 'NOT_REQUESTED',
}) =>
    {
      'identifier': 'fitrybe_pro',
      'isActive': isActive,
      'willRenew': willRenew,
      'latestPurchaseDate': '2026-12-29T10:00:00Z',
      'originalPurchaseDate': '2026-12-29T10:00:00Z',
      'productIdentifier': 'fitrybe_pro_yearly',
      'isSandbox': true,
      'ownershipType': 'PURCHASED',
      'store': 'APP_STORE',
      'periodType': period,
      'expirationDate': '2027-01-05T10:00:00Z',
      'unsubscribeDetectedAt': null,
      'billingIssueDetectedAt': problem,
      'verification': verification,
    };

Map<String, dynamic> _customer([Map<String, dynamic>? pro]) => {
      'entitlements': {
        'all': {'fitrybe_pro': ?pro},
        'active': {if (pro?['isActive'] == true) 'fitrybe_pro': pro},
        'verification': 'NOT_REQUESTED',
      },
      'allPurchaseDates': <String, dynamic>{},
      'activeSubscriptions': <String>[],
      'allPurchasedProductIdentifiers': <String>[],
      'nonSubscriptionTransactions': <dynamic>[],
      'firstSeen': '2026-12-29T10:00:00Z',
      'originalAppUserId': 'u1',
      'allExpirationDates': <String, dynamic>{},
      'requestDate': '2026-12-29T10:00:00Z',
      'managementURL': 'https://apps.apple.com/account/subscriptions',
      'subscriptionsByProductIdentifier': <String, dynamic>{},
    };

Map<String, dynamic> _package(String type, double price,
        {Map<String, dynamic>? intro, Map<String, dynamic>? free}) =>
    {
      'identifier': type == 'ANNUAL' ? r'$rc_annual' : r'$rc_monthly',
      'packageType': type,
      'presentedOfferingContext': {'offeringIdentifier': 'default'},
      'product': {
        'identifier': 'pro_$type',
        'description': '',
        'title': 'Fitrybe Pro',
        'price': price,
        'priceString': '\$$price',
        'currencyCode': 'USD',
        'pricePerMonthString': r'$4.16',
        'introPrice': intro,
        'defaultOption': free == null
            ? null
            : {
                'id': 'yearly:trial',
                'storeProductId': 'fitrybe_pro:yearly',
                'productId': 'fitrybe_pro',
                'pricingPhases': <dynamic>[],
                'tags': <String>[],
                'isBasePlan': false,
                'isPrepaid': false,
                'freePhase': free,
              },
      },
    };

const _week = {
  'price': 0,
  'priceString': r'$0.00',
  'period': 'P1W',
  'cycles': 1,
  'periodUnit': 'WEEK',
  'periodNumberOfUnits': 1,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('purchases_flutter');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late List<MethodCall> calls;
  late Map<String, dynamic> customer;
  late Object? Function(MethodCall call)? answer;

  Iterable<String> names() => calls.map((c) => c.method);

  setUp(() {
    calls = [];
    customer = _customer();
    answer = null;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      final special = answer?.call(call);
      if (special != null) return special;
      return switch (call.method) {
        'getCustomerInfo' || 'restorePurchases' => customer,
        'logIn' => {'customerInfo': customer, 'created': false},
        'getOfferings' => {
            'all': <String, dynamic>{},
            'current': {
              'identifier': 'default',
              'serverDescription': '',
              'metadata': <String, Object>{},
              'availablePackages': <dynamic>[],
              'annual': _package('ANNUAL', 49.99, intro: _week),
              'monthly': _package('MONTHLY', 8.99),
            },
          },
        'checkTrialOrIntroductoryPriceEligibility' => {
            'pro_ANNUAL': {'status': 2, 'description': ''},
            'pro_MONTHLY': {'status': 3, 'description': ''},
          },
        _ => null,
      };
    });
  });
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(channel, null);
  });

  test('sets up once, for the person signed in, then switches', () async {
    final store = RevenueCatStore('key');
    await Future.wait([store.status('u1'), store.status('u1')]);
    expect(names().where((n) => n == 'setupPurchases'), hasLength(1));
    final setup = calls.first.arguments as Map;
    expect(setup['appUserId'], 'u1');
    expect(setup['apiKey'], 'key');
    expect(setup['automaticDeviceIdentifierCollectionEnabled'], isFalse);

    await store.status('u2');
    final login = calls.singleWhere((c) => c.method == 'logIn');
    expect((login.arguments as Map)['appUserID'], 'u2');
    await store.status('u2');
    expect(names().where((n) => n == 'logIn'), hasLength(1));
  });

  test('never answers for the last person when switching fails', () async {
    final store = RevenueCatStore('key');
    customer = _customer(_entitlement());
    expect((await store.status('u1')).isActive, isTrue);
    answer = (c) => c.method == 'logIn'
        ? throw PlatformException(code: '${PurchasesErrorCode.networkError.index}')
        : null;
    final offline = throwsA(isA<ProException>()
        .having((e) => e.problem, 'problem', ProProblem.offline));
    await expectLater(store.status('u2'), offline);
    await expectLater(store.restore('u2'), offline);
    answer = null;
    await store.status('u2');
    expect(names().last, 'getCustomerInfo');
  });

  test('reads a subscription', () {
    ProStatus read(Map<String, dynamic>? pro) =>
        RevenueCatStore.read(CustomerInfo.fromJson(_customer(pro)));
    expect(read(null).isActive, isFalse);
    expect(read(_entitlement(isActive: false)).isActive, isFalse);
    expect(read(_entitlement(verification: 'FAILED')).isActive, isFalse);
    final s = read(_entitlement(
        period: 'TRIAL', willRenew: false, problem: '2026-12-30T10:00:00Z'));
    expect((s.isActive, s.isTrial, s.willRenew, s.hasPaymentProblem),
        (true, true, false, true));
    expect(s.endsAt!.toUtc(), DateTime.utc(2027, 1, 5, 10));
    expect(s.manageUrl, contains('apple.com'));
  });

  test('an iPhone only promises a trial to someone who can have it', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    var plans = await RevenueCatStore('key').plans('u1');
    expect(plans.map((p) => p.isYearly), [true, false]);
    expect(plans.first.trial, '7 days');
    expect(plans.first.price, r'$49.99');
    expect(plans.first.perMonth, r'$4.16');
    expect(plans.last.trial, isNull);
    expect(plans.last.perMonth, isNull);

    answer = (c) => c.method.startsWith('checkTrial')
        ? {'pro_ANNUAL': {'status': 1, 'description': ''}}
        : null;
    plans = await RevenueCatStore('key').plans('u1');
    expect(plans.first.trial, isNull);
  });

  test('Android takes the trial from what Google offers', () {
    ProPlan plan(String unit, int value) => RevenueCatStore.planOf(
          Package.fromJson(_package('ANNUAL', 49.99, free: {
            'billingPeriod': {'unit': unit, 'value': value, 'iso8601': ''},
            'price': {'formatted': 'Free', 'amountMicros': 0, 'currencyCode': 'USD'},
          })),
        );
    expect(plan('DAY', 7).trial, '7 days');
    expect(plan('WEEK', 1).trial, '7 days');
    expect(plan('MONTH', 1).trial, '1 month');
    expect(
        RevenueCatStore.planOf(
            Package.fromJson(_package('ANNUAL', 49.99, intro: _week))).trial,
        isNull);
  });

  test('says there is nothing to sell when no plans are set up', () async {
    answer = (c) =>
        c.method == 'getOfferings' ? {'all': <String, dynamic>{}} : null;
    await expectLater(RevenueCatStore('key').plans('u1'),
        throwsA(isA<ProException>()));
  });

  test('what can go wrong while paying', () {
    ProProblem of(PurchasesErrorCode c) => RevenueCatStore.problemFor(c);
    expect(of(PurchasesErrorCode.purchaseCancelledError), ProProblem.cancelled);
    expect(of(PurchasesErrorCode.paymentPendingError), ProProblem.pending);
    expect(of(PurchasesErrorCode.offlineConnectionError), ProProblem.offline);
    expect(of(PurchasesErrorCode.receiptAlreadyInUseError), ProProblem.elsewhere);
    expect(of(PurchasesErrorCode.configurationError), ProProblem.other);
  });

  test('the saving is never overstated', () {
    ProPlan plan(bool y, double amount, [String currency = 'USD']) => ProPlan(
        isYearly: y, price: '', amount: amount, currency: currency);
    expect(ProPlan.saving(plan(true, 49.99), plan(false, 8.99)), 53);
    expect(ProPlan.saving(plan(true, 120), plan(false, 10)), isNull);
    expect(ProPlan.saving(plan(true, 50, 'INR'), plan(false, 9)), isNull);
    expect(ProPlan.saving(plan(true, 50), plan(false, 0)), isNull);
  });
}
