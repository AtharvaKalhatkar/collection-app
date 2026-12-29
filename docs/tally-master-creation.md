# Create missing Tally items and customer ledgers

Select sales bills and open **Send to Tally → Items & new ledgers**. Choose the target Tally company. Existing names can be selected; new customer and item details must be reviewed before creation. Customer ledgers are created under Sundry Debtors with bill-wise tracking. Item details include base/alternate units and conversion, stock group, HSN, GST, MRP and standard rates. Invoice quantities and amounts are not changed by a name mapping.

Direct mode uses the existing desktop/localhost Tally connection. A fresh company/master check precedes creation, dependent units and stock groups are created first, and each created master is read back. Bill sending starts only after all required masters are available. Existing masters are never altered by this feature. No opening stock or opening balances are copied. After an interrupted request, reload from Tally before retrying; some masters may already exist.

On the hosted HTTPS PWA, use a fresh **All Masters XML** export from the chosen Tally company. Review the missing masters and download their XML. Import that file into Tally first, then export/import the matched sales XML. Downloading XML does not mark a voucher or master as accepted. Live presence checks need the existing local Tally connection; the hosted browser cannot access that connection directly.

Stock name choices are saved per ERP firm and Tally company on this device. Party choices additionally distinguish With GST and Without GST, and are shared with receipt matching. ERP item and outlet names remain unchanged.

## Cheque bank details

In Send Receipts to Tally, expand **Ledgers & bill allocations**. When the bank transaction type is Cheque/DD, **Cheque issuing bank** searches bank names from the loaded Tally ledger metadata, the bank ledgers, and recorded cheque names. A bank can also be typed as printed on the cheque. The receiving ledger and issuing bank are separate values.

The issuing bank is exported as `BANKNAME` inside `BANKALLOCATIONS.LIST`, alongside the instrument number and date. An empty issuing bank blocks a cheque allocation. Choices are stored per receipt and target company. Verification detects a missing/different issuing bank on an existing linked voucher; **Review update** can update the payment details without creating another receipt, subject to the existing accounting checks.

Recorded names are matched against the actual loaded Tally bank names. For example, HDFC matches HDFC BANK; case, spacing, Bank/Limited suffixes and common abbreviations such as SBI are handled. Only unique matches are selected automatically; ambiguous names remain available for review. The original collection record is not renamed.

Implementation references: [Tally master XML](https://help.tallysolutions.com/sample-xml/), [GST schema](https://help.tallysolutions.com/gst-schema/), [Tally cheque receipt workflow](https://help.tallysolutions.com/record-receipt-transactions/).

Validation uses a simulated Tally transport plus widget tests at phone and desktop widths. A real Tally installation is not available in this development environment; company-specific acceptance still needs checking in the user's Tally company.
