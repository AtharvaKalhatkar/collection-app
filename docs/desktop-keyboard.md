# Desktop keyboard operation

Press **F1** in the ERP for the shortcut guide. **Ctrl+K** opens a searchable list
of enabled actions and fields on the current screen. Type an action (for example
“send selected tally”, “bank details”, or “export”), use Up/Down to choose, then
Enter. Esc closes the menu and restores focus.

| Key | Operation |
| --- | --- |
| Ctrl+S | Save / accept the current entry, using its normal validation |
| Ctrl+P | Print / preview; choose a format if more than one is available |
| P | Print / preview when not typing in a field |
| Ctrl+N | New / add; choose the entry type when several are available |
| Ctrl+F | Focus search; choose a field if there is more than one |
| Ctrl+E | Export; choose the format when several are available |
| Ctrl+K | Search current actions and fields |
| Tab / Shift+Tab | Next / previous control |
| Enter / Space | Activate the focused button, checkbox or dropdown |
| Up / Down | Navigate lists and dropdown options |
| Esc | Dismiss suggestions or a popup, then return one step |
| F8 / F9 | Sales / purchase |
| F6 / F10 | Receipts / day book |
| F4 / F3 | Delivery dispatch / delivery process |
| F5 / F7 | Stock / accounting |
| F2 | Date (context-specific) |
| Alt+P / Alt+I / Alt+S | Party or ledger / stock item / stock list |
| Alt+F5 / Alt+F6 / Alt+F9 | Debit note / credit note / purchase order |

Existing field-specific keys take priority, including the voucher grid's Enter
and arrow navigation. Text editing retains Ctrl+A/C/X/V and ordinary letters.
Inactive tabs, covered routes and disabled controls are excluded from the action
menu. Commands use the existing buttons' callbacks, permissions and confirmations.
Multiple matching actions present a choice rather than guessing.

Esc from purchase, debit/credit note and purchase-order entry returns to the
register with the draft retained. Sales entry, master creation and edited receipt
entry ask before discarding. Esc at the ERP home does not exit the application.
For long lazy-loaded lists, filter/search or scroll to the relevant records first.
System file dialogs and the system print dialog use their native keyboard controls.

Regression coverage: `desktop_keyboard_workspace_test.dart`,
`erp_desktop_keyboard_integration_test.dart`, and the existing sales, purchase,
receipt, report, register and stock tests.
