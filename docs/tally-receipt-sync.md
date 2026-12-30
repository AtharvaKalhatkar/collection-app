# Receipt transfer to Tally

Open **Billing ERP → Receipt Collection → Recorded receipts**. Tick the receipts
you want, then choose **Send selected to Tally**. Only those visible, selected
receipts open in the review dialog, already selected. Date, route and search
filters narrow the register; hidden receipts are never included. Use **All**
or **View all dates** to include older collections. **Pending bills** opens
the payment-entry workspace. Office and Super Admin logins have
access; transferring is disabled while a restored backup is awaiting review.

## Sending

1. Select the ERP firm and load its company from the local Tally connection.
2. Select receipts. Existing sales-ledger choices are reused separately for each
   firm, Tally company, outlet and billing type. Exact unique matches are proposed;
   other names require selection under **Ledgers & bill allocations**.
3. Select **Verify selected**. Missing account/party ledgers, missing or settled
   bill references, excessive allocations and existing vouchers are identified.
   Choose an actual outstanding reference if Tally uses another bill name.
4. Select **Send matched**. The service rechecks Tally before each write. Results
   appear separately for each receipt, journal or cheque-clearance entry.
5. Correct failed entries and verify again. Confirmed receipts are skipped on
   subsequent sends. A network timeout is **Result unknown**, not a failed import:
   reload/verify to reconcile it with Tally before retrying.

Direct transfer uses the existing Windows desktop connection to Tally's XML
HTTP port 9000, or the existing local bridge at `http://localhost:5050`. A hosted
HTTPS PWA cannot use that local-only bridge. It offers **Import ledger XML** and
**Export XML** instead. XML download does not mean Tally accepted the vouchers;
offline bill references and prior imports are explicitly unverified. Import a
download once, then verify with a live connection. An existing native binary
needs a new build to include this feature; rebuilding the PWA does not update it.

## Accounting and corrections

- All drafts come from the complete original collection, using the same
  accounting service as the ERP ledger. They never use a report projection.
- Cash, UPI, NEFT and cheque details are preserved. Non-cash receipts use the
  mapped bank ledger; mode and transaction reference are retained in narration.
  Under the selected bank, **Bank transaction type** offers `Cheque/DD`,
  `e-Fund Transfer`, `UPI` and `Others`. Defaults follow the receipt mode; an
  override is saved per receipt and target company. The mapped Tally party name
  is used in bank allocations as well as the accounting ledger entries.
- Multiple invoice allocations use `Agst Ref`; discounts use a mapped Discount
  Allowed ledger; advances use `On Account`.
- Consolidated cash becomes a separate cash portion in each firm's books.
  Automatic cross-firm payments credit the other firm directly inside the
  receiving firm's receipt. For example, Purva receiving ₹320 for two ₹160
  bills records Bank Dr ₹320, customer Cr ₹160 against the Purva bill, and
  Manas inter-firm account Cr ₹160. Only Manas gets the linked journal:
  Purva inter-firm account Dr ₹160 and customer Cr ₹160 against its bill.
  There is no additional Purva journal or customer On Account for Manas's
  share. Genuine excess advances still use On Account. Later manual transfers
  retain their original dated paired journals. Switch ERP firm and send both batches. Tally companies do not share
  an atomic transaction: a successful batch in one company does not confirm the
  other. A failed entry blocks its later dependent entries in the same batch.
- Awaiting cheques use the existing clearing ledger. Clearance adds a Contra
  with the actual cheque date when available. Bounced receipts are excluded;
  any prior Tally posting must be reviewed separately, not silently deleted.
- Stable GUIDs, remote accounting-content comparison and a durable device
  write-ahead log protect sequential retries and recovery after lost responses.
  The local log and ledger choices are included in full device backups. If a
  previously confirmed receipt or sales invoice has been deleted in Tally, a
  successful live lookup allows it to be sent again. Receipt outstanding bills
  must still be valid. Existing vouchers are skipped; failed lookups and
  unresolved transfers with a lost response do not permit a blind resend.
- Date/payment-detail corrections require an explicit **Review update**. Only
  the known linked voucher is altered by Master ID, and only if its last accepted
  accounting content still matches. Changed amounts/allocations or manual Tally
  edits require accounting review. This workflow never deletes Tally entries.
- Original pre-feature receipt numbers are also checked to flag legacy imports
  without the new GUID. Unrelated/manual voucher numbers cannot be inferred as
  equivalent payments; reconciling them is an accounting review task.

## Verification

`test/tally_receipt_sync_test.dart` uses a stateful fake Tally transport to test
cash and bank posting, cross-firm entries, partial/multiple bills, discounts,
advances, exact rejection messages, missing mappings, overpayment prevention,
lost-response reconciliation, safe date corrections, manual-edit protection,
and mobile/desktop layouts. The existing sales, accounting, receipt-date and
local-bridge suites provide regression coverage.

A real Tally installation is not available in this development environment.
Before a production batch, use a copied Tally company and verify one cash, bank,
partial, and cross-firm receipt against the Receipt Register and Bills Receivable.
No live accounting vouchers were posted during development.

## Duplicate and deleted-voucher results

Both sales and receipt sends read the selected live Tally company before writing.
An existing voucher displays **Duplicate entry — not sent**, with its number
and company; the batch summary counts it as **duplicates skipped**, separately
from sent and failed entries. If a previously confirmed voucher has been deleted
from Tally, it can be created again after live verification. Receipts also require
valid outstanding references. Failed reads or an unresolved prior transfer never
count as proof of deletion. Nothing in this workflow deletes ERP or Tally data.

## Transfer markers in the registers

Sales rows and recorded receipts show a labelled green badge after confirmed
acceptance, or “Already in Tally” after a duplicate lookup. Unsent entries are
grey, failures red, and uncertain/changed or partly sent receipts amber. A
mixed-firm receipt is green only when every required voucher is confirmed in
each firm's selected Tally company. The full receipt is used even in a filtered
firm view. Exporting XML alone never marks an entry as sent.

Badges read the existing device-local transfer history and survive reopening
the app; they do not claim live presence or sync status between devices. The
tooltip shows the last recorded time and company. New confirmations retain a
content fingerprint so subsequent ERP edits require review. Older historical
confirmations without a fingerprint show the last recorded transfer. A fresh
receipt review removes green when Tally reports the voucher missing or changed;
the existing live checks and safe-resend rules still control all writes.

## Updating the earlier cross-firm format

Live verification checks for old receiving-company journals before creating or
updating a combined receipt. If the earlier receipt exists alone and exactly
matches its previous expected layout, **Review update** previews the proposed
ledger split and alters that same Master ID after another live check. The
receipt number, bank total and customer bill allocations are preserved.

If an old source journal exists or its transfer is unconfirmed, conversion is
blocked with its reference. Review the receipt and journal together in Tally;
the ERP does not delete vouchers or credit the inter-firm account twice. Manual
edits, different bill references and failed lookups also block conversion.
After confirmed vouchers are deleted from Tally, live verification can allow
recreation when no old source journal remains and bill references are valid.
The destination journal requires live confirmation of the source receipt.

## Deleted voucher after an unknown transfer

If an earlier send lost its confirmation and a live lookup now finds no voucher,
verification shows **Confirm deleted / not in Tally**. Check the displayed company,
party, date, amount and receipt reference in Tally first. After confirming, the
ERP rechecks the live company, ledgers, outstanding bills and dependencies. A
successful check marks the entry Ready; it does not send anything. Choose
**Send matched** to send, which checks Tally again before writing.

The confirmation is recorded in the existing transfer history; voucher identity
and earlier Tally IDs are preserved. An existing voucher is reconciled instead
of unlocked. Failed reads, conflicting entries, invalid allocations and leftover
source journals keep the transfer blocked. Cancel leaves the previous status
unchanged. This recovery requires a live connection and cannot use imported
ledger XML as proof of absence.

## Inter-firm ledgers without bill-wise tracking

Receipt and journal verification reads `IsBillWiseOn` from the live company's
ledger masters. If an inter-firm account explicitly has this setting disabled,
Tally may retain its debit/credit but omit the auxiliary `New Ref`. Verification
accepts only that absent inter-firm reference; it still compares the exact ledger,
signed amount, date, narration, customer allocations and requested bank details.
Unknown settings, bill-wise accounts, altered references and missing customer
bill references remain blocked. Verification does not change any Tally master.
Conflicts now identify the differing ledger, amount, references or bank fields
instead of only reporting that ERP and Tally differ.

Tally may export an empty `BILLALLOCATIONS.LIST` row instead of omitting the
collection. Semantic verification ignores only rows with an empty name, empty
bill type and zero amount. Named, typed or nonzero allocations remain significant;
customer invoice allocations must still match, and omitted inter-firm references
still require the live ledger's bill-wise setting to be explicitly disabled.
Raw saved fingerprints remain unchanged for edit/race checks.

The receipt register now shows a destination firm's linked settlement with its
own share and bill references, labelled with the receiving firm. These display
views do not add to the destination's cash, online or cheque receipt totals.
Selecting a linked row sends the original receipt to the Tally review dialog,
which selects the destination journal. Opening or printing it uses the original
receipt. Shared accounting statements and stored receipt records are unchanged.
