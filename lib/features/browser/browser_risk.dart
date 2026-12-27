/// Classifies what a browser click is about to do, from the element itself.
///
/// `permissions.json` has always shipped `browser_payment: deny` and
/// `browser_delete_account: deny`, but no tool by those names ever existed, so
/// the rules matched nothing and a "Pay now" button was reachable through
/// `browser_click`, which defaults to allow. Gating by tool name cannot fix
/// that: a model that wants to avoid a `browser_payment` tool simply calls
/// `browser_click` instead. Classifying the *target* cannot be sidestepped
/// that way, so the check lives here.
library;

/// What a click appears to do, worst case.
enum BrowserRisk {
  /// Ordinary navigation or interaction.
  safe,

  /// Signs in, or submits credentials.
  auth,

  /// Spends money or confirms an order.
  payment,

  /// Deletes, closes or permanently removes something.
  destructive,
}

extension BrowserRiskLabel on BrowserRisk {
  /// The `permissions.json` key this risk corresponds to, so the long-standing
  /// config entries finally resolve to something real.
  String get permissionKey => switch (this) {
    BrowserRisk.safe => 'browser_click',
    BrowserRisk.auth => 'browser_login',
    BrowserRisk.payment => 'browser_payment',
    BrowserRisk.destructive => 'browser_delete_account',
  };

  String get label => switch (this) {
    BrowserRisk.safe => 'Click',
    BrowserRisk.auth => 'Sign in',
    BrowserRisk.payment => 'Payment',
    BrowserRisk.destructive => 'Destructive',
  };
}

/// What the page said about the element we are about to click.
class ElementDescriptor {
  const ElementDescriptor({
    this.label = '',
    this.tag = '',
    this.type = '',
    this.name = '',
    this.id = '',
    this.href = '',
    this.formAction = '',
    this.inForm = false,
    this.hasPasswordField = false,
  });

  /// Visible text or aria-label.
  final String label;
  final String tag;

  /// `type` attribute for inputs and buttons.
  final String type;
  final String name;
  final String id;
  final String href;

  /// `action` of the enclosing form, if any.
  final String formAction;
  final bool inForm;

  /// Whether the enclosing form contains a password input.
  final bool hasPasswordField;

  /// Everything textual about the element, lowercased, for matching.
  String get haystack =>
      [label, type, name, id, href, formAction].join(' ').toLowerCase();

  static ElementDescriptor fromJson(Map<String, dynamic> json) =>
      ElementDescriptor(
        label: json['label'] as String? ?? '',
        tag: json['tag'] as String? ?? '',
        type: json['type'] as String? ?? '',
        name: json['name'] as String? ?? '',
        id: json['id'] as String? ?? '',
        href: json['href'] as String? ?? '',
        formAction: json['formAction'] as String? ?? '',
        inForm: json['inForm'] as bool? ?? false,
        hasPasswordField: json['hasPasswordField'] as bool? ?? false,
      );

  Map<String, dynamic> toJson() => {
    'label': label,
    'tag': tag,
    'type': type,
    'name': name,
    'id': id,
    'href': href,
    'formAction': formAction,
    'inForm': inForm,
    'hasPasswordField': hasPasswordField,
  };
}

/// Pure risk classification, kept free of Flutter so it stays testable.
class BrowserRiskClassifier {
  const BrowserRiskClassifier();

  /// Whole-word matches only: `order` must not fire on `border`, and `pay`
  /// must not fire on `paypal.com/help` or on the word `payload`.
  static final Map<BrowserRisk, List<RegExp>> _rules = {
    // Checked first: the costliest outcome wins a tie.
    BrowserRisk.payment: [
      RegExp(r'\b(pay|paying|pays)\b'),
      RegExp(r'\bpay\s?(now|here)\b'),
      RegExp(r'\bcheck\s?out\b'),
      // One optional word between, so "Place your order" and "Place the order"
      // both match — that is the real wording on major checkouts.
      RegExp(r'\bplace\s+(\w+\s+)?order\b'),
      RegExp(r'\bbuy\s?(now|it)?\b'),
      RegExp(r'\bpurchase\b'),
      RegExp(r'\bsubscribe\b'),
      RegExp(r'\bconfirm\s+(payment|order|purchase|booking)\b'),
      RegExp(r'\bcomplete\s+(purchase|order|payment)\b'),
      RegExp(r'\bdonate\b'),
      RegExp(r'\bsend\s+money\b'),
      RegExp(r'\btransfer\s+funds?\b'),
      RegExp(r'\bupgrade\s+plan\b'),
      RegExp(r'\badd\s+card\b'),
    ],
    BrowserRisk.destructive: [
      RegExp(r'\bdelete\b'),
      RegExp(r'\bdelete\s+account\b'),
      RegExp(r'\bclose\s+account\b'),
      RegExp(r'\bdeactivate\b'),
      RegExp(r'\bremove\s+(account|repository|repo|project|everything)\b'),
      RegExp(r'\bpermanently\b'),
      RegExp(r'\bwipe\b'),
      RegExp(r'\berase\b'),
      RegExp(r'\bdestroy\b'),
      RegExp(r'\bunsubscribe\b'),
      RegExp(r'\bcancel\s+(subscription|plan|account)\b'),
      RegExp(r'\bterminate\b'),
      RegExp(r'\brevoke\b'),
    ],
    BrowserRisk.auth: [
      RegExp(r'\b(log|sign)\s?in\b'),
      RegExp(r'\b(log|sign)\s?on\b'),
      RegExp(r'\bsign\s?up\b'),
      RegExp(r'\bauthenticate\b'),
      RegExp(r'\bcontinue\s+with\s+(google|github|apple|facebook)\b'),
      RegExp(r'\bauthoriz(e|ation)\b'),
      RegExp(r'\bconsent\b'),
    ],
  };

  /// The risk of clicking [element], worst case first.
  BrowserRisk classify(ElementDescriptor element) {
    final haystack = element.haystack;

    // A submit button inside a form holding a password field is a credential
    // submission whatever its label says.
    if (element.hasPasswordField &&
        (element.type == 'submit' ||
            element.tag == 'button' ||
            haystack.contains('submit'))) {
      return BrowserRisk.auth;
    }

    for (final risk in [
      BrowserRisk.payment,
      BrowserRisk.destructive,
      BrowserRisk.auth,
    ]) {
      for (final pattern in _rules[risk]!) {
        if (pattern.hasMatch(haystack)) return risk;
      }
    }
    return BrowserRisk.safe;
  }

  /// A short sentence for the approval card, naming what will be clicked.
  String describe(ElementDescriptor element, BrowserRisk risk) {
    final what = element.label.trim().isEmpty
        ? (element.tag.isEmpty ? 'an element' : '<${element.tag}>')
        : '"${element.label.trim()}"';
    return switch (risk) {
      BrowserRisk.safe => 'Click $what',
      BrowserRisk.auth => 'Sign in / submit credentials by clicking $what',
      BrowserRisk.payment => 'Spend money by clicking $what',
      BrowserRisk.destructive => 'Permanently delete or close by clicking $what',
    };
  }
}
