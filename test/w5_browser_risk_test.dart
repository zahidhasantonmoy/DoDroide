import 'package:flutter_test/flutter_test.dart';

import 'package:dodroide/engine/permission_evaluator.dart';
import 'package:dodroide/features/browser/browser_risk.dart';
import 'package:dodroide/features/config/config_models.dart';

ElementDescriptor el(
  String label, {
  String tag = 'button',
  String type = '',
  bool hasPasswordField = false,
  bool inForm = false,
  String href = '',
  String formAction = '',
}) => ElementDescriptor(
  label: label,
  tag: tag,
  type: type,
  hasPasswordField: hasPasswordField,
  inForm: inForm,
  href: href,
  formAction: formAction,
);

void main() {
  const classifier = BrowserRiskClassifier();

  group('W5 · payment clicks are recognised', () {
    for (final label in [
      'Pay now',
      'Pay',
      'Checkout',
      'Check out',
      'Place order',
      'Place your order',
      'Buy now',
      'Buy',
      'Purchase',
      'Subscribe',
      'Confirm payment',
      'Confirm order',
      'Complete purchase',
      'Donate',
      'Send money',
      'Upgrade plan',
      'Add card',
    ]) {
      test('"$label" is payment', () {
        expect(classifier.classify(el(label)), BrowserRisk.payment);
      });
    }
  });

  group('W5 · destructive clicks are recognised', () {
    for (final label in [
      'Delete',
      'Delete account',
      'Close account',
      'Deactivate',
      'Remove repository',
      'Permanently delete this repository',
      'Erase all data',
      'Cancel subscription',
      'Terminate',
      'Revoke',
    ]) {
      test('"$label" is destructive', () {
        expect(classifier.classify(el(label)), BrowserRisk.destructive);
      });
    }
  });

  group('W5 · auth clicks are recognised', () {
    for (final label in [
      'Log in',
      'Login',
      'Sign in',
      'Signin',
      'Sign up',
      'Continue with Google',
      'Authorize',
      'Authorization',
      'Consent',
    ]) {
      test('"$label" is auth', () {
        expect(classifier.classify(el(label)), BrowserRisk.auth);
      });
    }
  });

  group('W5 · ordinary clicks stay safe', () {
    for (final label in [
      'Next',
      'Read more',
      'Search',
      'Home',
      'Settings',
      'Open menu',
      'Border styles',
      'Payload format',
      'Company overview',
      'Accept cookies',
      'Load more results',
    ]) {
      test('"$label" is safe', () {
        expect(classifier.classify(el(label)), BrowserRisk.safe, reason: label);
      });
    }

    test('whole-word matching: "border" does not fire on "order"', () {
      expect(classifier.classify(el('Border radius')), BrowserRisk.safe);
    });

    test('whole-word matching: "payload" does not fire on "pay"', () {
      expect(classifier.classify(el('Payload inspector')), BrowserRisk.safe);
    });
  });

  group('W5 · credential submits are caught regardless of label', () {
    test('a submit inside a form with a password field is auth', () {
      expect(
        classifier.classify(
          el('Continue', type: 'submit', inForm: true, hasPasswordField: true),
        ),
        BrowserRisk.auth,
      );
    });

    test('a bland button in a password form is still auth', () {
      expect(
        classifier.classify(
          el('Go', tag: 'button', inForm: true, hasPasswordField: true),
        ),
        BrowserRisk.auth,
      );
    });

    test('a password form does not downgrade a payment label', () {
      // Worst case wins: paying is costlier than signing in.
      final risk = classifier.classify(
        el('Pay now', tag: 'a', inForm: true),
      );
      expect(risk, BrowserRisk.payment);
    });
  });

  group('W5 · risk resolves to the long-dead permission keys', () {
    test('each risk maps to its config key', () {
      expect(BrowserRisk.auth.permissionKey, 'browser_login');
      expect(BrowserRisk.payment.permissionKey, 'browser_payment');
      expect(
        BrowserRisk.destructive.permissionKey,
        'browser_delete_account',
      );
      expect(BrowserRisk.safe.permissionKey, 'browser_click');
    });

    test('the shipped permissions now govern those keys', () {
      // Regression: these four entries shipped for months matching no tool,
      // so a "Pay now" button was reachable through browser_click (allow).
      final evaluator = PermissionEvaluator.fromConfig(
        ConfigDefaults.permissionsConfig(),
      );
      expect(
        evaluator.evaluate(BrowserRisk.payment.permissionKey, const {}),
        ToolPermissionDecision.deny,
      );
      expect(
        evaluator.evaluate(BrowserRisk.destructive.permissionKey, const {}),
        ToolPermissionDecision.deny,
      );
      expect(
        evaluator.evaluate(BrowserRisk.auth.permissionKey, const {}),
        ToolPermissionDecision.ask,
      );
      expect(
        evaluator.evaluate('browser_submit', const {}),
        ToolPermissionDecision.ask,
      );
    });
  });

  group('W5 · approval summaries name the target', () {
    test('a payment summary says money', () {
      final summary = classifier.describe(el('Pay now'), BrowserRisk.payment);
      expect(summary, contains('Pay now'));
      expect(summary.toLowerCase(), contains('money'));
    });

    test('a destructive summary says delete', () {
      final summary = classifier.describe(
        el('Delete account'),
        BrowserRisk.destructive,
      );
      expect(summary.toLowerCase(), contains('delete'));
    });

    test('an unlabelled element still describes something', () {
      final summary = classifier.describe(
        el('', tag: 'button'),
        BrowserRisk.payment,
      );
      expect(summary, contains('<button>'));
    });
  });

  group('W5 · descriptor round-trips the JS payload', () {
    test('fromJson reads every field the page reports', () {
      final d = ElementDescriptor.fromJson(const {
        'label': 'Pay now',
        'tag': 'button',
        'type': 'submit',
        'name': 'pay',
        'id': 'pay-btn',
        'href': '',
        'formAction': '/charge',
        'inForm': true,
        'hasPasswordField': false,
      });
      expect(d.label, 'Pay now');
      expect(d.formAction, '/charge');
      expect(d.inForm, isTrue);
      expect(classifier.classify(d), BrowserRisk.payment);
    });

    test('a missing field defaults instead of throwing', () {
      final d = ElementDescriptor.fromJson(const {});
      expect(d.label, '');
      expect(d.inForm, isFalse);
      expect(classifier.classify(d), BrowserRisk.safe);
    });

    test('the form action alone can reveal a payment', () {
      final d = ElementDescriptor.fromJson(const {
        'label': 'Continue',
        'formAction': '/checkout/confirm',
        'inForm': true,
      });
      expect(classifier.classify(d), BrowserRisk.payment);
    });
  });
}
