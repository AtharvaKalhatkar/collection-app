/// Buyer-registration presentation and receivable partition, never a tax rate.
enum BillingType {
  withGst,
  withoutGst;

  String get label => this == withGst ? 'With GST' : 'Without GST';

  static BillingType fromJson(Object? value) =>
      value == 'withoutGst' ? withoutGst : withGst;

  String buyerGstDisplay(String gstin) => this == withoutGst || gstin.trim().isEmpty
      ? 'Unregistered'
      : gstin.trim();

  String ledgerName(String outletName) => '$outletName · $label';
}
