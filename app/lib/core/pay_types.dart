/// The five kinds of payment. Every payment method you add is one of these, and the rules go by the kind:
/// SPayLater stays out of the weekly cap, e-wallet and debit are what detected payments default to.
const payTypeLabels = {'ewallet': 'E-wallet', 'debit': 'Debit', 'credit_card': 'Credit card', 'cash': 'Cash', 'spaylater': 'SPayLater'};

/// What to show for how an entry was paid: the method's name when it has one, else its kind.
String paidWith(String type, String? method) => (method != null && method.trim().isNotEmpty) ? method : (payTypeLabels[type] ?? type);
