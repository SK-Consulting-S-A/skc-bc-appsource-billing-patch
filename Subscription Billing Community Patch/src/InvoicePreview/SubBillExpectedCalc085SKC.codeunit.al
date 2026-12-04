namespace SKC.Subscription;

using Microsoft.Finance.Currency;
using Microsoft.SubscriptionBilling;

/// <summary>
/// Reimplements the standard module's per-period price arithmetic so partner code can
/// derive what a subscription line should cost for an arbitrary window.
///
/// The standard equivalents on table "Subscription Line" (UnitPriceForPeriod,
/// UnitPriceAndCostForPeriod, CalculatePeriodCountAndDaysCount, GetBillingPeriodRatio,
/// CalculateNextToDate) are all marked internal and therefore cannot be called from a
/// dependent extension. The logic is mirrored here rather than approximated, because
/// naive day-weighting produces different results: the standard module counts whole
/// base periods and day-prorates only the remainder.
///
/// Reading "Calculation Base Amount" directly is not a substitute. That field is the
/// price for a single Billing Base Period, so using it for a window spanning several
/// base periods under-charges by the number of periods involved.
/// </summary>
codeunit 70631069 SubBillExpectedCalc085SKC
{
    Access = Public;
    Permissions =
        tabledata "Billing Line" = R,
        tabledata "Billing Line Archive" = R,
        tabledata Currency = R,
        tabledata "Subscription Header" = R,
        tabledata "Subscription Line" = R;

    /// <summary>
    /// Period end date honouring the line's Period Calculation setting.
    /// </summary>
    procedure CalculatePeriodEnd(SubLine: Record "Subscription Line"; PeriodFormula: DateFormula; PeriodStart: Date): Date
    var
        LastDateInLastMonth: Date;
        ReferenceDate: Date;
        DistanceToEndOfMonth: Integer;
    begin
        case SubLine."Period Calculation" of
            SubLine."Period Calculation"::"Align to Start of Month":
                exit(CalcDate(PeriodFormula, PeriodStart) - 1);
            SubLine."Period Calculation"::"Align to End of Month":
                begin
                    ReferenceDate := GetBillingReferenceDate(SubLine);
                    DistanceToEndOfMonth := CalcDate('<CM>', ReferenceDate) - ReferenceDate;
                    if DistanceToEndOfMonth > 2 then
                        exit(CalcDate(PeriodFormula, PeriodStart) - 1);
                    LastDateInLastMonth := CalcDate('<CM>', CalcDate(PeriodFormula, PeriodStart));
                    exit(LastDateInLastMonth - DistanceToEndOfMonth - 1);
                end;
        end;
    end;

    /// <summary>
    /// Expected unit price, quantity and amount for a billing period, following the
    /// standard module's convention. Returns false for usage-based lines, whose amounts
    /// come from usage data rather than contract terms, and for incomplete terms.
    /// </summary>
    procedure ExpectedForPeriod(SubLine: Record "Subscription Line"; PeriodFrom: Date; PeriodTo: Date; var ExpectedUnitPrice: Decimal; var ExpectedQuantity: Decimal; var ExpectedAmount: Decimal): Boolean
    var
        Currency: Record Currency;
        PeriodFormula: DateFormula;
        BillingPeriodRatio: Decimal;
        PeriodPrice: Decimal;
        FollowUpDays: Integer;
        FollowUpPeriodDays: Integer;
        PeriodCount: Integer;
    begin
        Clear(ExpectedUnitPrice);
        Clear(ExpectedQuantity);
        Clear(ExpectedAmount);

        if SubLine."Usage Based Billing" then
            exit(false);
        if (PeriodFrom = 0D) or (PeriodTo = 0D) or (PeriodFrom > PeriodTo) then
            exit(false);
        if (Format(SubLine."Billing Base Period") = '') or (Format(SubLine."Billing Rhythm") = '') then
            exit(false);

        SubLine.CalcFields(Quantity);
        ExpectedQuantity := SubLine.Quantity;

        // Rhythm longer than the base period: the price applies per base period, and the
        // base period is the counting unit. Otherwise the price is scaled by the ratio and
        // the rhythm becomes the counting unit.
        BillingPeriodRatio := GetBillingPeriodRatio(SubLine."Billing Rhythm", SubLine."Billing Base Period");
        if BillingPeriodRatio > 1 then begin
            PeriodPrice := SubLine.Price;
            PeriodFormula := SubLine."Billing Base Period";
        end else begin
            PeriodPrice := SubLine.Price * BillingPeriodRatio;
            PeriodFormula := SubLine."Billing Rhythm";
        end;

        CalculatePeriodCountAndDaysCount(SubLine, PeriodFormula, PeriodFrom, PeriodTo, PeriodCount, FollowUpDays, FollowUpPeriodDays);
        ExpectedUnitPrice := PeriodPrice * PeriodCount;
        if FollowUpPeriodDays <> 0 then
            ExpectedUnitPrice += PeriodPrice / FollowUpPeriodDays * FollowUpDays;

        Currency.Initialize(SubLine."Currency Code");
        ExpectedUnitPrice := Round(ExpectedUnitPrice, Currency."Unit-Amount Rounding Precision");
        ExpectedAmount := Round(
            ExpectedUnitPrice * ExpectedQuantity * (1 - SubLine."Discount %" / 100),
            Currency."Amount Rounding Precision");
        exit(true);
    end;

    /// <summary>
    /// Expected unit price, quantity and amount for the period of a billing line, from the
    /// current terms of its subscription line.
    /// </summary>
    /// <param name="BillingLine">The billing line whose period is evaluated.</param>
    /// <param name="ExpectedUnitPrice">Returns the expected unit price for the period.</param>
    /// <param name="ExpectedQuantity">Returns the current subscription quantity.</param>
    /// <param name="ExpectedAmount">Returns the expected line amount after discount.</param>
    /// <returns>False when the subscription line is missing, usage based, or has incomplete terms.</returns>
    procedure ExpectedForBillingLine(BillingLine: Record "Billing Line"; var ExpectedUnitPrice: Decimal; var ExpectedQuantity: Decimal; var ExpectedAmount: Decimal): Boolean
    var
        SubLine: Record "Subscription Line";
    begin
        Clear(ExpectedUnitPrice);
        Clear(ExpectedQuantity);
        Clear(ExpectedAmount);
        if not SubLine.Get(BillingLine."Subscription Line Entry No.") then
            exit(false);
        exit(ExpectedForPeriod(SubLine, BillingLine."Billing from", BillingLine."Billing to", ExpectedUnitPrice, ExpectedQuantity, ExpectedAmount));
    end;

    /// <summary>
    /// Expected values for a document line created from one or more billing lines. Unit
    /// prices and amounts of all billing lines on the document line are summed, matching how
    /// document creation aggregates them; the quantity is the subscription quantity.
    /// </summary>
    /// <param name="DocumentNo">The sales or purchase document number stamped on the billing lines.</param>
    /// <param name="DocumentLineNo">The document line number stamped on the billing lines.</param>
    /// <param name="ExpectedUnitPrice">Returns the summed expected unit price.</param>
    /// <param name="ExpectedQuantity">Returns the subscription quantity.</param>
    /// <param name="ExpectedAmount">Returns the summed expected amount after discount.</param>
    /// <returns>False when no billing line on the document line has calculable terms.</returns>
    procedure ExpectedForDocumentLine(DocumentNo: Code[20]; DocumentLineNo: Integer; var ExpectedUnitPrice: Decimal; var ExpectedQuantity: Decimal; var ExpectedAmount: Decimal): Boolean
    var
        BillingLine: Record "Billing Line";
        LineExpectedAmount: Decimal;
        LineExpectedQuantity: Decimal;
        LineExpectedUnitPrice: Decimal;
        Found: Boolean;
    begin
        Clear(ExpectedUnitPrice);
        Clear(ExpectedQuantity);
        Clear(ExpectedAmount);

        BillingLine.SetRange("Document No.", DocumentNo);
        BillingLine.SetRange("Document Line No.", DocumentLineNo);
        if BillingLine.FindSet() then
            repeat
                if ExpectedForBillingLine(BillingLine, LineExpectedUnitPrice, LineExpectedQuantity, LineExpectedAmount) then begin
                    ExpectedUnitPrice += LineExpectedUnitPrice;
                    ExpectedAmount += LineExpectedAmount;
                    ExpectedQuantity := LineExpectedQuantity;
                    Found := true;
                end;
            until BillingLine.Next() = 0;
        exit(Found);
    end;

    /// <summary>
    /// True when the actual value differs from the expected value by more than the tolerance.
    /// The tolerance is the larger of the absolute amount and the percentage of the expected
    /// value, so small lines are judged by the amount and large lines by the percentage.
    /// </summary>
    /// <param name="Expected">The expected value.</param>
    /// <param name="Actual">The actual value.</param>
    /// <param name="ToleranceAmount">The absolute tolerance.</param>
    /// <param name="TolerancePct">The tolerance as a percentage of the expected value.</param>
    /// <returns>True if the deviation exceeds the tolerance.</returns>
    procedure DeviationExceedsTolerance(Expected: Decimal; Actual: Decimal; ToleranceAmount: Decimal; TolerancePct: Decimal): Boolean
    var
        Tolerance: Decimal;
    begin
        Tolerance := Abs(ToleranceAmount);
        if Abs(Expected) * Abs(TolerancePct) / 100 > Tolerance then
            Tolerance := Abs(Expected) * Abs(TolerancePct) / 100;
        exit(Abs(Expected - Actual) > Tolerance);
    end;

    /// <summary>
    /// Per-unit price for a window inside an enclosing billing period, day-weighted
    /// across that period. Used for interim charges when a quantity changes part way
    /// through a period.
    /// </summary>
    procedure ProRataUnitPriceForWindow(SubLine: Record "Subscription Line"; PeriodFrom: Date; PeriodTo: Date; WindowFrom: Date; WindowTo: Date; var ProRataUnitPrice: Decimal): Boolean
    var
        Currency: Record Currency;
        FullPeriodUnitPrice: Decimal;
        UnusedAmount: Decimal;
        UnusedQuantity: Decimal;
        PeriodDays: Integer;
        WindowDays: Integer;
    begin
        Clear(ProRataUnitPrice);

        if (PeriodFrom = 0D) or (PeriodTo = 0D) or (PeriodFrom > PeriodTo) then
            exit(false);
        if (WindowFrom = 0D) or (WindowTo = 0D) or (WindowFrom > WindowTo) then
            exit(false);
        if (WindowFrom < PeriodFrom) or (WindowTo > PeriodTo) then
            exit(false);

        if not ExpectedForPeriod(SubLine, PeriodFrom, PeriodTo, FullPeriodUnitPrice, UnusedQuantity, UnusedAmount) then
            exit(false);
        if FullPeriodUnitPrice = 0 then
            exit(false);

        PeriodDays := PeriodTo - PeriodFrom + 1;
        WindowDays := WindowTo - WindowFrom + 1;
        if PeriodDays <= 0 then
            exit(false);

        Currency.Initialize(SubLine."Currency Code");
        ProRataUnitPrice := Round(FullPeriodUnitPrice * WindowDays / PeriodDays, Currency."Unit-Amount Rounding Precision");
        exit(ProRataUnitPrice <> 0);
    end;

    local procedure CalculatePeriodCountAndDaysCount(SubLine: Record "Subscription Line"; PeriodFormula: DateFormula; StartDate: Date; EndDate: Date; var PeriodCount: Integer; var FollowUpDays: Integer; var FollowUpPeriodDays: Integer)
    var
        DateFormulaManagement: Codeunit "Date Formula Management";
        CumulativeFormula: DateFormula;
        Letter: Char;
        LastDayInNextPeriod: Date;
        LastDayInPreviousPeriod: Date;
        FormulaInteger: Integer;
    begin
        Clear(PeriodCount);
        Clear(FollowUpDays);
        Clear(FollowUpPeriodDays);
        LastDayInNextPeriod := StartDate - 1;
        DateFormulaManagement.FindDateFormulaType(PeriodFormula, FormulaInteger, Letter);

        // The formula is rebuilt cumulatively from StartDate on each pass rather than
        // stepped period by period, which matters for month-end alignment.
        repeat
            Evaluate(CumulativeFormula, '<' + Format((PeriodCount + 1) * FormulaInteger) + Letter + '>');
            LastDayInPreviousPeriod := LastDayInNextPeriod;
            LastDayInNextPeriod := CalculatePeriodEnd(SubLine, CumulativeFormula, StartDate);
            if LastDayInNextPeriod <= EndDate then
                PeriodCount += 1;
        until LastDayInNextPeriod >= EndDate;

        if LastDayInNextPeriod <> EndDate then begin
            FollowUpDays := EndDate - LastDayInPreviousPeriod;
            if IsSingleMonthPeriod(StartDate, EndDate, PeriodFormula) then
                FollowUpPeriodDays := Date2DMY(CalcDate('<CM>', EndDate), 1)
            else
                FollowUpPeriodDays := LastDayInNextPeriod - LastDayInPreviousPeriod;
        end;
    end;

    local procedure GetBillingPeriodRatio(BillingRhythm: DateFormula; BillingBasePeriod: DateFormula): Decimal
    var
        DateFormulaManagement: Codeunit "Date Formula Management";
        BillingBasePeriodCount: Integer;
        BillingPeriodCount: Integer;
    begin
        DateFormulaManagement.FindDateFormulaTypeForComparison(BillingRhythm, BillingPeriodCount);
        DateFormulaManagement.FindDateFormulaTypeForComparison(BillingBasePeriod, BillingBasePeriodCount);
        exit(BillingPeriodCount / BillingBasePeriodCount);
    end;

    /// <summary>
    /// The reference date is the line start date unless an earlier billing line or archive
    /// recorded a shifted reference, which makes the calculation history dependent.
    /// </summary>
    local procedure GetBillingReferenceDate(SubLine: Record "Subscription Line"): Date
    var
        BillingLine: Record "Billing Line";
        BillingLineArchive: Record "Billing Line Archive";
    begin
        BillingLine.SetRange("Subscription Header No.", SubLine."Subscription Header No.");
        BillingLine.SetRange("Subscription Line Entry No.", SubLine."Entry No.");
        BillingLine.SetRange("Billing Reference Date Changed", true);
        if BillingLine.FindLast() then
            exit(BillingLine."Billing to" + 1);

        BillingLineArchive.SetRange("Subscription Header No.", SubLine."Subscription Header No.");
        BillingLineArchive.SetRange("Subscription Line Entry No.", SubLine."Entry No.");
        BillingLineArchive.SetRange("Billing Reference Date Changed", true);
        if BillingLineArchive.FindLast() then
            exit(BillingLineArchive."Billing to" + 1);

        exit(SubLine."Subscription Line Start Date");
    end;

    local procedure IsSingleMonthPeriod(StartDate: Date; EndDate: Date; PeriodFormula: DateFormula): Boolean
    begin
        exit((Date2DMY(StartDate, 2) = Date2DMY(EndDate, 2)) and
             (Date2DMY(StartDate, 3) = Date2DMY(EndDate, 3)) and
             (Format(PeriodFormula) = '1M'));
    end;
}
