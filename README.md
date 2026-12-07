# Subscription Billing Community Patch

A comprehensive bugfixing and enhancement app for Microsoft Subscription Billing. Addresses known issues, improves stability, and extends functionality with community-driven fixes.

## Publisher

[SK Consulting S.A.](https://www.skc.lu)

## Requirements

- Microsoft Dynamics 365 Business Central online (v28.0+)
- [Subscription Billing](https://appsource.microsoft.com/en-us/product/dynamics-365-business-central/PUBID.microsoftdynsmb%7CAID.sub-billing%7CPAPPID.3099ffc7-4cf7-4df6-9b96-7e4bc2bb587c) by Microsoft

## Features

### Auto-Renewal Management

Prevents subscription lines from closing when they should renew indefinitely. When **Auto-Renewal** is enabled on a subscription line, the extension term and notice period are backed up and automatically restored whenever the standard module attempts to close the line. Includes automatic reopening of linked customer contract lines.

- Toggle auto-renewal per subscription line
- Backs up and restores Extension Term, Notice Period, and Term Until
- Intercepts standard close events to reopen subscription and contract lines
- Batch procedure to reopen all auto-renewal lines at once
- Links orphan vendor subscription lines to their contracts
- Integration events (`OnBeforeAutoReopenSubscriptionLine`, `OnAfterAutoReopenSubscriptionLine`) for custom logic

### Quantity Change Tracking

Captures every subscription header quantity change into a dedicated audit history table, recording old quantity, new quantity, delta, change date, and user.

- Full audit trail of quantity modifications on subscription headers
- Links each change to the relevant subscription line entry
- History viewable via assist-edit on the Service Object quantity field and as a list part

### Interim Billing

Generates pro-rata billing lines for mid-period quantity changes so customers are charged (or credited) for the difference immediately, rather than waiting for the next billing cycle.

- Computes pro-rata amounts based on days remaining in the current billing period
- Creates customer billing lines for unbilled quantity deltas
- Blocks regular billing proposals until interim changes are processed
- Tracks interim billing status (billed flag, document number, dates) on the quantity history
- Available via **Create Interim Billing** action on the Customer Contract page
- The window is priced against the latest invoiced period that still nets to a charge, and stops before a later period that is already invoiced, so a renewal is never billed twice
- Changes dated on or after the next billing date are left to the regular billing run instead of blocking proposals
- Interim lines carry their own billing template, and deleting them does not reset Next Billing Date
- Starting quantities, same-day corrections and changes that cancel out are not billed
- Extensions can exclude rows (`OnBeforeIncludeQuantityChange`) or defer them (`OnBeforeCreateInterimBillingLine`)
- `ProcessContractNo` and `CreateInterimDocuments` run without UI, return a result text and keep Next Billing Date

### Cancel and Credit Memo Handling

Keeps billing dates and deferrals consistent when Recurring Billing invoices are cancelled or credited.

- **Cancel keeps covered periods** — cancelling or correcting a Recurring Billing invoice only moves Next Billing Date back as far as no other posted invoice still bills the period. Fully credited periods do not count as billed. When nothing else covers the period, the user is asked whether to bill it again
- **Credit memos against deferred invoices** — when Subscription Billing releases an invoice's contract deferrals for a corrective credit memo, the credit memo line posts to the contract deferral account, so revenue is not reversed twice
- **Billed-through date** — fully credited periods are ignored when Next Billing Date is derived from the billing archive
- **Credit matching** — a public, read-only codeunit (`SubCreditMatch085SKC`) tells which subscriptions of a posted invoice a posted credit memo credits in full

### Expiring Subscription Cues

Adds a Role Center cue part showing subscription lines approaching their end date, giving proactive visibility into upcoming expirations.

- **Expiring in 30 days** — active lines ending within the next month
- **Expiring in 90 days** — active lines ending within three months
- **Past end date** — lines whose end date has passed but are not yet closed
- Drill-down opens a filtered list with actions to view billing status or open the contract
- Embedded in the **Subscription Billing Role Center**

### Contract Status

Derives a lifecycle status for every customer subscription contract from the aggregate state of its subscription lines, so a contract list answers "what is actually still running" without opening each card.

- **Active** — at least one open line with no imminent expiration
- **Expiring** — at least one open line ending within 90 days
- **Ending** — every open line already has an end date, so the contract is winding down
- **Closed** — all lines are closed
- Colour-coded on the **Customer Contracts** list and the **Customer Contract** card
- Maintained automatically by event subscribers on Subscription Line and Cust. Sub. Contract Line changes, with a **Refresh Status** action and a batch recalculation entry point

### Billing Readiness

Answers the question a billing run cannot: which subscription lines are set up in a way that guarantees a wrong or missing invoice. Available both as a Role Center cue part and as a per-contract check.

- **Zero-price lines** — active lines with a quantity but no price, which produce zero-amount invoices
- **Contracts with zero-price lines** — the contracts behind those lines
- **Stale billing** — lines overdue by more than one full Billing Rhythm cycle plus a 14-day grace period. The deadline is computed from each line's own rhythm, so monthly, quarterly, and yearly subscriptions are judged correctly instead of against one fixed day count
- **No contract assigned** — active lines not attached to any customer contract, which can never be billed
- **No next billing date** — active lines that never appear in a billing proposal
- Every cue drills down to the offending lines or contracts
- **Check Billing Readiness** action on the Customer Contract card reports the same checks for a single contract

### Billing Status & History

A detailed status card for any subscription line, combining live billing state with historical invoice data.

- Status indicator (active, expiring soon, fully invoiced, closed)
- Next invoice amount preview (pro-rata calculation from billing base period and rhythm)
- Days until auto-close countdown
- Total invoiced amount from billing line archives
- Last invoice drill-down to the posted sales invoice
- Billing history list part with posting dates and document links

### Contract Management Utilities

Maintenance codeunits for fixing data inconsistencies and consolidating contracts.

- **Contract Merge** — consolidates multiple customer contracts per customer into one, moving all contract lines and updating linked subscription lines. Supports dry-run mode and detailed logging.
- **Contract Line Sync** — synchronizes closed state between subscription lines and their customer contract lines, clearing orphaned next billing dates.
- **Currency Fix** — repairs subscription lines with missing currency factors: clears LCY-like codes or recalculates foreign currency factors from exchange rates and recomputes LCY amount fields.

### Dynamic Standard Deferrals

Recognises subscription revenue and cost through standard Business Central
deferral schedules whose periods follow the billing period exactly, instead of
through contract deferrals that only reach profit and loss when the release
report is run each month.

A standard deferral template fixes the number of periods, but a subscription
line carries its own Billing from/to on every invoice. The schedule is therefore
rebuilt from those two dates whenever the amount, the discount, or the period
changes; the template supplies only the deferral account and the description.
The whole future-dated schedule is then written by standard posting inside the
invoice transaction, so nothing recurring can be forgotten.

- **Deferral method per line** — `Setup Default`, `Subscription Deferral`,
  `Standard Dynamic`, or `No Deferral`, resolved against a company default in
  Subscription Contract Setup. The default is `Subscription Deferral`, so
  installing the extension changes nothing until the method is switched.
- **Dynamic deferral templates** — a flag on the standard Deferral Template that
  hands period calculation to the billing period and locks the calculation
  method, start date, and period count that it overrides.
- **Template resolution** — the line override first, then the invoicing item's
  default deferral template, then a customer or vendor fallback in setup.
- **Merged billing lines** — a document line built from several unequal or
  non-adjacent billing lines (for example an interim window and the regular
  term) gets one schedule per billing line, summed by posting date, so period
  amounts match what was billed for each period.
- **Exact period geometry** — a partial first or last month is prorated by day,
  whole months in between are equal, and the final period absorbs the rounding
  so the schedule always totals the document line.
- **Mutual exclusion** — selecting the dynamic engine switches
  `Create Contract Deferrals` off, and posting is blocked if a line would still
  run both engines and defer the same amount twice.
- **Customer and vendor, invoices and credit memos** — the method is stamped on
  the billing proposal, carried into the document and the archive, and rebuilt
  immediately before posting from the current amounts.
- **Simulation, rebuild, and audit** — calculate a schedule for any period and
  amount without a document, rebuild the schedules on a draft document, or check
  posted schedules against their line totals and against leftover contract
  deferral rows.

### Page Extensions

Extends standard Subscription Billing pages with additional fields and actions.

- **Service Commitments** — editable Next Billing Date (for migration fixes), Next Invoice Amount, Auto-Renewal toggle, actions to Set End Date, Cancel, Reopen, Show Billing Status, and Open Contract
- **Customer Contracts (list)** — colour-coded Contract Status
- **Customer Contract Line Subpage** — Next Invoice Amount, Subscription Closed indicator, Open Subscription action
- **Closed Customer Contract Line Subpage** — Open Subscription action
- **Customer Contract** — Contract Status, Check Billing Readiness, Refresh Status, and Create Interim Billing actions
- **Get Vendor Contract Lines** — Select All, Deselect All, and select or deselect every line of the current contract in one step
- **Recurring Billing** — deferral method and dynamic deferral template stamped on each proposal line
- **Service Object** — Quantity history assist-edit and list part
- **Service Objects (list)** — derived subscription status (Active, Partially Closed, Closed), Version, and a dimension-value filter with a matching clear action
- **Subscription Contract Setup** — default deferral method, customer and vendor
  dynamic deferral templates, and the dynamic deferral analysis log
- **Deferral Template Card and List** — Dynamic Subscription Schedule toggle,
  with the fields it overrides locked while it is on

### API Surfaces

Seventeen OData v4 API pages under `skconsulting/subscriptionBilling/v1.0` for external integrations and migration tooling.

| Endpoint | Source Table | Access |
|----------|-------------|--------|
| `customerSubscriptionContracts` | Customer Subscription Contract | Read / Modify / Delete |
| `vendorSubscriptionContracts` | Vendor Subscription Contract | Full CRUD |
| `subscriptionHeaders` | Subscription Header | Read / Modify (quantity, UoM, dates) |
| `subscriptionBillingLines` | Billing Line (Customer) | Read-only |
| `vendorBillingLines` | Billing Line (Vendor) | Read-only |
| `customerBillingLineArchives` | Billing Line Archive (Customer) | Read / Modify |
| `vendorBillingLineArchives` | Billing Line Archive (Vendor) | Read / Insert / Modify |
| `customerSubscriptionContractDeferrals` | Cust. Sub. Contract Deferral | Read-only |
| `subscriptionLineArchives` | Subscription Line Archive | Insert / Delete |
| `importedSubscriptionLines` | Imported Subscription Line | Full CRUD |
| `dynamicDeferralSetups` | Subscription Contract Setup | Read / Modify |
| `dynamicDeferralTemplates` | Deferral Template | Read / Insert / Modify |
| `dynamicDeferralHeaders` | Deferral Header | Read-only |
| `dynamicDeferralLines` | Deferral Line | Read-only |
| `dynamicDeferralAnalyses` | Dynamic Deferral Analysis | Read-only |
| `dynamicDeferralTools` | Subscription Contract Setup | Actions only |
| `postedContractInvoices` | Sales Invoice Header (Recurring Billing) | Read-only, `cancelWithRebill` action |

`postedContractInvoices({id})/Microsoft.NAV.cancelWithRebill` cancels a posted
Recurring Billing invoice. The body `{ "rebillCancelledPeriod": true | false }`
decides, without a dialog, whether a period no other invoice covers is billed again.

`dynamicDeferralTools` exposes three bound actions. Each returns a run
identifier in `lastRunId`; read the detail from `dynamicDeferralAnalyses`.

| Action | Body | Effect |
|--------|------|--------|
| `simulateSchedule` | `billingFrom`, `billingTo`, `totalAmount`, `currencyCode` | Calculates a schedule without touching a document |
| `rebuildDocument` | `isSales`, `documentType`, `documentNo` | Rebuilds the dynamic schedules on one draft document |
| `auditDeferrals` | `fromDate`, `toDate`, `documentNoFilter` | Compares posted schedules against their line totals |

### Setup

Everything that changes posting behaviour is off until you switch it on in
**Subscription Contract Setup**:

- **Enable Interim Billing** — turns on the quantity change history and interim billing
- **Lock Calculation Base % at 100** — keeps Calculation Base % at 100 on subscription lines
- **Default Deferral Method** — `Subscription Deferral` (standard behaviour) until you choose `Standard Dynamic`
- **Customer / Vendor Dynamic Deferral Template** — fallback templates for the dynamic engine
- **Validate Billing Lines Against Contract** — marks open proposal lines Update Required when a subscription quantity changes

### Telemetry

Sent with `Session.LogMessage` (system metadata only) to the publisher's Application Insights resource:

| Event ID | Meaning |
|---|---|
| SBP-0001 | Subscription line reopened by auto-renewal |
| SBP-0002 | Auto-renewal batch completed |
| SBP-0003 | Customer contract line reopened by auto-renewal |
| SBP-0004 | Vendor subscription lines linked to their contract |
| SBP-0005 | Archive Next Billing Date fix batch completed |
| SBP-0006 | Next Billing Date corrected from the billing archive |
| SBP-0007 | Subscription line closed after the archive fix |
| SBP-0008 | Next Billing Date kept after a cancel or correction |

### Permissions

A single assignable permission set (`SubBillPatch085SKC`) covers all custom tables, codeunits, pages, and API pages included in the extension.

## Build & CI/CD

This project uses [AL-Go for GitHub](https://aka.ms/AL-Go) for continuous integration and delivery.

Automated tests live in the `Subscription Billing Community Patch.Test` app, which AL-Go builds and runs as a
test folder (`testFolders` in `.AL-Go/settings.json`). The test framework is installed automatically because the
test app depends on Microsoft `Library Assert`. The tests cover the dynamic deferral schedule split, the
expected-amount tolerance check, interim billing eligibility of quantity changes, and the credit-memo-aware billing
archive checks.

## Contributing

Community contributions are welcome. **Open a GitHub issue first**, then send a
pull request from a fork. Maintainers review every pull request before merge.

- [Contributing guide](CONTRIBUTING.md)
- [Code of Conduct](CODE_OF_CONDUCT.md)
- [Support](SUPPORT.md)
- [Security policy](SECURITY.md)
- Privacy / DPO: [dpo@skc.lu](mailto:dpo@skc.lu)
- General contact: [info@skc.lu](mailto:info@skc.lu)

## License

This repository is licensed under the [MIT License](LICENSE).
