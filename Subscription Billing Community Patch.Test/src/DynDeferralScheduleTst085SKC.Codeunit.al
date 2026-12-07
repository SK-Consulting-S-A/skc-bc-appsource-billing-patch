namespace SKC.Subscription.Test;

using Microsoft.Finance.GeneralLedger.Setup;
using Microsoft.SubscriptionBilling;
using SKC.Subscription;
using System.TestLibraries.Utilities;

/// <summary>
/// Tests the period split of the dynamic standard deferral engine: CalculateSchedule,
/// CalculateLineSchedule and GetNumberOfPeriods of codeunit DynSubDeferralMgmt085SKC.
/// </summary>
codeunit 50100 DynDeferralScheduleTst085SKC
{
    Subtype = Test;
    TestPermissions = Disabled;

    var
        Assert: Codeunit "Library Assert";
        DeferralMgmt: Codeunit DynSubDeferralMgmt085SKC;
        IsInitialized: Boolean;
        PeriodAmountLbl: Label 'Amount of period %1', Comment = '%1 = Line No.', Locked = true;
        PeriodEndLbl: Label 'Period end of period %1', Comment = '%1 = Line No.', Locked = true;
        PeriodNotFoundLbl: Label 'Period %1 was not found', Comment = '%1 = Line No.', Locked = true;
        PostingDateLbl: Label 'Posting date of period %1', Comment = '%1 = Line No.', Locked = true;

    [Test]
    procedure WholeMonthsGetEqualAmounts()
    var
        TempPeriod: Record DynDeferralAnalysis085SKC temporary;
    begin
        // [SCENARIO] A billing period made of whole calendar months is split into equal months.
        Initialize();

        // [GIVEN] A billing period from 1 January to 31 December and an amount of 1200
        // [WHEN] The schedule is calculated
        DeferralMgmt.CalculateSchedule(20260101D, 20261231D, 1200, '', TempPeriod);

        // [THEN] There are twelve periods of 100, each covering one whole calendar month
        Assert.AreEqual(12, TempPeriod.Count(), 'Number of periods');
        TempPeriod.FindSet();
        repeat
            Assert.AreEqual(100, TempPeriod.Amount085SKC, StrSubstNo(PeriodAmountLbl, TempPeriod.LineNo085SKC));
            Assert.AreEqual(CalcDate('<-CM>', TempPeriod.PeriodStart085SKC), TempPeriod.PostingDate085SKC, StrSubstNo(PostingDateLbl, TempPeriod.LineNo085SKC));
            Assert.AreEqual(CalcDate('<CM>', TempPeriod.PeriodStart085SKC), TempPeriod.PeriodEnd085SKC, StrSubstNo(PeriodEndLbl, TempPeriod.LineNo085SKC));
        until TempPeriod.Next() = 0;
        Assert.AreEqual(1200, SumAmounts(TempPeriod), 'Schedule total');
    end;

    [Test]
    procedure PartialFirstAndLastMonthAreProratedByDay()
    var
        TempPeriod: Record DynDeferralAnalysis085SKC temporary;
    begin
        // [SCENARIO] A partial first and last month are prorated by day; whole months in between are equal.
        Initialize();

        // [GIVEN] A billing period from 15 January to 14 April (17 + 28 + 31 + 14 = 90 days) and an amount of 900, i.e. 10 per day
        // [WHEN] The schedule is calculated
        DeferralMgmt.CalculateSchedule(20260115D, 20260414D, 900, '', TempPeriod);

        // [THEN] January gets 17 days (170), April gets 14 days (140) and February and March share the rest equally (295 each)
        Assert.AreEqual(4, TempPeriod.Count(), 'Number of periods');
        AssertPeriod(TempPeriod, 1, 20260115D, 20260131D, 170);
        AssertPeriod(TempPeriod, 2, 20260201D, 20260228D, 295);
        AssertPeriod(TempPeriod, 3, 20260301D, 20260331D, 295);
        AssertPeriod(TempPeriod, 4, 20260401D, 20260414D, 140);
        Assert.AreEqual(900, SumAmounts(TempPeriod), 'Schedule total');
    end;

    [Test]
    procedure LastPeriodAbsorbsRounding()
    var
        TempPeriod: Record DynDeferralAnalysis085SKC temporary;
    begin
        // [SCENARIO] The final period absorbs the rounding difference.
        Initialize();

        // [GIVEN] A billing period of three whole months and an amount of 100 that cannot be split evenly
        // [WHEN] The schedule is calculated
        DeferralMgmt.CalculateSchedule(20260101D, 20260331D, 100, '', TempPeriod);

        // [THEN] The first two months get 33.33 and the last month gets 33.34
        Assert.AreEqual(3, TempPeriod.Count(), 'Number of periods');
        AssertPeriod(TempPeriod, 1, 20260101D, 20260131D, 33.33);
        AssertPeriod(TempPeriod, 2, 20260201D, 20260228D, 33.33);
        AssertPeriod(TempPeriod, 3, 20260301D, 20260331D, 33.34);
    end;

    [Test]
    procedure ScheduleTotalEqualsAmount()
    var
        TempPeriod: Record DynDeferralAnalysis085SKC temporary;
    begin
        // [SCENARIO] The periods always add up to the amount, also across a year end with partial months.
        Initialize();

        // [GIVEN] A billing period from 10 January to 9 January of the next year and an amount of 1000
        // [WHEN] The schedule is calculated
        DeferralMgmt.CalculateSchedule(20260110D, 20270109D, 1000, '', TempPeriod);

        // [THEN] There are 13 periods and their total is exactly 1000
        Assert.AreEqual(13, TempPeriod.Count(), 'Number of periods');
        Assert.AreEqual(1000, SumAmounts(TempPeriod), 'Schedule total');
        AssertPeriod(TempPeriod, 1, 20260110D, 20260131D, Round(22 * 1000 / 365, 0.01));
        AssertPeriod(TempPeriod, 13, 20270101D, 20270109D, 1000 - SumAmountsBefore(TempPeriod, 13));
    end;

    [Test]
    procedure SinglePartialMonthGetsFullAmount()
    var
        TempPeriod: Record DynDeferralAnalysis085SKC temporary;
    begin
        // [SCENARIO] A billing period inside a single month produces one period with the full amount.
        Initialize();

        // [GIVEN] A billing period from 10 to 20 March and an amount of 50
        // [WHEN] The schedule is calculated
        DeferralMgmt.CalculateSchedule(20260310D, 20260320D, 50, '', TempPeriod);

        // [THEN] There is one period of 50 from 10 to 20 March
        Assert.AreEqual(1, TempPeriod.Count(), 'Number of periods');
        AssertPeriod(TempPeriod, 1, 20260310D, 20260320D, 50);
    end;

    [Test]
    procedure InvalidRangeGivesEmptySchedule()
    var
        TempPeriod: Record DynDeferralAnalysis085SKC temporary;
    begin
        // [SCENARIO] A blank or reversed billing period produces no periods and clears earlier output.
        Initialize();

        // [GIVEN] A buffer that already holds a schedule
        DeferralMgmt.CalculateSchedule(20260101D, 20260331D, 300, '', TempPeriod);

        // [WHEN] The schedule is calculated for a billing period that ends before it starts
        DeferralMgmt.CalculateSchedule(20260301D, 20260201D, 300, '', TempPeriod);

        // [THEN] The buffer is empty
        Assert.AreEqual(0, TempPeriod.Count(), 'Number of periods for a reversed range');

        // [WHEN] The schedule is calculated without a start date
        DeferralMgmt.CalculateSchedule(0D, 20260201D, 300, '', TempPeriod);

        // [THEN] The buffer is empty
        Assert.AreEqual(0, TempPeriod.Count(), 'Number of periods without a start date');
    end;

    [Test]
    procedure NumberOfPeriodsCountsTouchedMonths()
    begin
        // [SCENARIO] GetNumberOfPeriods counts the calendar months a billing period touches.
        Initialize();

        // [GIVEN] Several billing periods
        // [WHEN] The number of periods is calculated
        // [THEN] It is the number of calendar months touched, and 0 for an invalid period
        Assert.AreEqual(12, DeferralMgmt.GetNumberOfPeriods(20260101D, 20261231D), 'Whole year');
        Assert.AreEqual(2, DeferralMgmt.GetNumberOfPeriods(20260315D, 20260414D), 'Mid-month to mid-month');
        Assert.AreEqual(2, DeferralMgmt.GetNumberOfPeriods(20261215D, 20270114D), 'Across a year end');
        Assert.AreEqual(1, DeferralMgmt.GetNumberOfPeriods(20260310D, 20260310D), 'Single day');
        Assert.AreEqual(4, DeferralMgmt.GetNumberOfPeriods(20260115D, 20260414D), 'Partial first and last month');
        Assert.AreEqual(0, DeferralMgmt.GetNumberOfPeriods(20260201D, 20260131D), 'Reversed period');
        Assert.AreEqual(0, DeferralMgmt.GetNumberOfPeriods(0D, 20260131D), 'Blank start date');
        Assert.AreEqual(0, DeferralMgmt.GetNumberOfPeriods(20260101D, 0D), 'Blank end date');
    end;

    [Test]
    procedure UnevenAdjacentBillingLinesAreScheduledPerBillingLine()
    var
        TempPeriod: Record DynDeferralAnalysis085SKC temporary;
        BillingLine: Record "Billing Line";
        DocumentNo: Code[20];
    begin
        // [SCENARIO] A document line merging adjacent billing lines with different amounts is scheduled per billing line.
        Initialize();
        DocumentNo := 'TEST-DOC-1';
        DeleteBillingLines(DocumentNo);

        // [GIVEN] A document line made of an interim billing line for January (100) and a regular billing line for February to April (600)
        InsertBillingLine(BillingLine.Partner::Customer, DocumentNo, 10000, 20260101D, 20260131D, 100);
        InsertBillingLine(BillingLine.Partner::Customer, DocumentNo, 10000, 20260201D, 20260430D, 600);
        // [GIVEN] Billing lines of another document line and of the vendor side with the same document number, which must be ignored
        InsertBillingLine(BillingLine.Partner::Customer, DocumentNo, 20000, 20260101D, 20260430D, 5000);
        InsertBillingLine(BillingLine.Partner::Vendor, DocumentNo, 10000, 20260101D, 20260430D, 7000);

        // [WHEN] The line schedule is calculated for the merged range January to April and the document amount 700
        DeferralMgmt.CalculateLineSchedule(
            BillingLine.Partner::Customer, BillingLine."Document Type"::Invoice, DocumentNo, 10000,
            20260101D, 20260430D, 700, '', TempPeriod);

        // [THEN] January carries the interim amount and February to April share the regular amount, instead of 175 per month
        Assert.AreEqual(4, TempPeriod.Count(), 'Number of periods');
        AssertPeriod(TempPeriod, 1, 20260101D, 20260131D, 100);
        AssertPeriod(TempPeriod, 2, 20260201D, 20260228D, 200);
        AssertPeriod(TempPeriod, 3, 20260301D, 20260331D, 200);
        AssertPeriod(TempPeriod, 4, 20260401D, 20260430D, 200);
        Assert.AreEqual(700, SumAmounts(TempPeriod), 'Schedule total');
    end;

    [Test]
    procedure NonAdjacentBillingLinesLandInTheirOwnPeriods()
    var
        TempPeriod: Record DynDeferralAnalysis085SKC temporary;
        BillingLine: Record "Billing Line";
        DocumentNo: Code[20];
    begin
        // [SCENARIO] Billing lines with a gap between them only defer into their own months, numbered in date order.
        Initialize();
        DocumentNo := 'TEST-DOC-2';
        DeleteBillingLines(DocumentNo);

        // [GIVEN] A document line made of a billing line for March (100), created first, and one for January (300)
        InsertBillingLine(BillingLine.Partner::Customer, DocumentNo, 10000, 20260301D, 20260331D, 100);
        InsertBillingLine(BillingLine.Partner::Customer, DocumentNo, 10000, 20260101D, 20260131D, 300);

        // [WHEN] The line schedule is calculated for the merged range January to March and the document amount 400
        DeferralMgmt.CalculateLineSchedule(
            BillingLine.Partner::Customer, BillingLine."Document Type"::Invoice, DocumentNo, 10000,
            20260101D, 20260331D, 400, '', TempPeriod);

        // [THEN] January gets 300, March gets 100 and February, which no billing line covers, gets nothing
        Assert.AreEqual(2, TempPeriod.Count(), 'Number of periods');
        AssertPeriod(TempPeriod, 1, 20260101D, 20260131D, 300);
        AssertPeriod(TempPeriod, 2, 20260301D, 20260331D, 100);
        Assert.AreEqual(400, SumAmounts(TempPeriod), 'Schedule total');
    end;

    [Test]
    procedure DocumentAmountIsSharedByBillingLineWeight()
    var
        TempPeriod: Record DynDeferralAnalysis085SKC temporary;
        BillingLine: Record "Billing Line";
        DocumentNo: Code[20];
    begin
        // [SCENARIO] When the document amount differs from the billing line total, it is shared in proportion to the billing line amounts.
        Initialize();
        DocumentNo := 'TEST-DOC-3';
        DeleteBillingLines(DocumentNo);

        // [GIVEN] A document line made of billing lines for January (100) and February to April (200)
        InsertBillingLine(BillingLine.Partner::Customer, DocumentNo, 10000, 20260101D, 20260131D, 100);
        InsertBillingLine(BillingLine.Partner::Customer, DocumentNo, 10000, 20260201D, 20260430D, 200);

        // [WHEN] The line schedule is calculated for a document amount of 150, e.g. after a line discount
        DeferralMgmt.CalculateLineSchedule(
            BillingLine.Partner::Customer, BillingLine."Document Type"::Invoice, DocumentNo, 10000,
            20260101D, 20260430D, 150, '', TempPeriod);

        // [THEN] January gets one third (50) and February to April share two thirds (100), the last month absorbing the rounding
        Assert.AreEqual(4, TempPeriod.Count(), 'Number of periods');
        AssertPeriod(TempPeriod, 1, 20260101D, 20260131D, 50);
        AssertPeriod(TempPeriod, 2, 20260201D, 20260228D, 33.33);
        AssertPeriod(TempPeriod, 3, 20260301D, 20260331D, 33.33);
        AssertPeriod(TempPeriod, 4, 20260401D, 20260430D, 33.34);
        Assert.AreEqual(150, SumAmounts(TempPeriod), 'Schedule total');
    end;

    [Test]
    procedure EqualAdjacentBillingLinesKeepSingleRangeSchedule()
    var
        TempPeriod: Record DynDeferralAnalysis085SKC temporary;
        BillingLine: Record "Billing Line";
        DocumentNo: Code[20];
    begin
        // [SCENARIO] Equal billing periods that follow each other without a gap keep the single-range schedule.
        Initialize();
        DocumentNo := 'TEST-DOC-4';
        DeleteBillingLines(DocumentNo);

        // [GIVEN] A document line made of two equal monthly billing lines, 15 January to 14 February and 15 February to 14 March
        InsertBillingLine(BillingLine.Partner::Customer, DocumentNo, 10000, 20260115D, 20260214D, 100);
        InsertBillingLine(BillingLine.Partner::Customer, DocumentNo, 10000, 20260215D, 20260314D, 100);

        // [WHEN] The line schedule is calculated for the merged range and the document amount 200
        DeferralMgmt.CalculateLineSchedule(
            BillingLine.Partner::Customer, BillingLine."Document Type"::Invoice, DocumentNo, 10000,
            20260115D, 20260314D, 200, '', TempPeriod);

        // [THEN] The schedule is the calendar-month split of the whole range (59 days), not one slice per billing line
        Assert.AreEqual(3, TempPeriod.Count(), 'Number of periods');
        AssertPeriod(TempPeriod, 1, 20260115D, 20260131D, 57.63);
        AssertPeriod(TempPeriod, 2, 20260201D, 20260228D, 94.91);
        AssertPeriod(TempPeriod, 3, 20260301D, 20260314D, 47.46);
        Assert.AreEqual(200, SumAmounts(TempPeriod), 'Schedule total');
    end;

    local procedure Initialize()
    var
        GeneralLedgerSetup: Record "General Ledger Setup";
    begin
        if IsInitialized then
            exit;

        // Expected amounts are written for a currency rounded to cents.
        if not GeneralLedgerSetup.Get() then begin
            GeneralLedgerSetup.Init();
            GeneralLedgerSetup.Insert(false);
        end;
        if GeneralLedgerSetup."Amount Rounding Precision" <> 0.01 then begin
            GeneralLedgerSetup."Amount Rounding Precision" := 0.01;
            GeneralLedgerSetup.Modify(false);
        end;

        IsInitialized := true;
    end;

    local procedure InsertBillingLine(Partner: Enum "Service Partner"; DocumentNo: Code[20]; DocumentLineNo: Integer; BillingFrom: Date; BillingTo: Date; LineAmount: Decimal)
    var
        BillingLine: Record "Billing Line";
    begin
        BillingLine.Init();
        BillingLine."Entry No." := 0;
        BillingLine.Partner := Partner;
        BillingLine."Document Type" := BillingLine."Document Type"::Invoice;
        BillingLine."Document No." := DocumentNo;
        BillingLine."Document Line No." := DocumentLineNo;
        BillingLine."Billing from" := BillingFrom;
        BillingLine."Billing to" := BillingTo;
        BillingLine.Amount := LineAmount;
        BillingLine.Insert(false);
    end;

    local procedure DeleteBillingLines(DocumentNo: Code[20])
    var
        BillingLine: Record "Billing Line";
    begin
        BillingLine.SetRange("Document No.", DocumentNo);
        BillingLine.DeleteAll(false);
    end;

    local procedure AssertPeriod(var TempPeriod: Record DynDeferralAnalysis085SKC temporary; LineNo: Integer; ExpectedPostingDate: Date; ExpectedPeriodEnd: Date; ExpectedAmount: Decimal)
    begin
        TempPeriod.Reset();
        TempPeriod.SetRange(LineNo085SKC, LineNo);
        Assert.IsTrue(TempPeriod.FindFirst(), StrSubstNo(PeriodNotFoundLbl, LineNo));
        Assert.AreEqual(ExpectedPostingDate, TempPeriod.PostingDate085SKC, StrSubstNo(PostingDateLbl, LineNo));
        Assert.AreEqual(ExpectedPostingDate, TempPeriod.PeriodStart085SKC, StrSubstNo(PostingDateLbl, LineNo));
        Assert.AreEqual(ExpectedPeriodEnd, TempPeriod.PeriodEnd085SKC, StrSubstNo(PeriodEndLbl, LineNo));
        Assert.AreEqual(ExpectedAmount, TempPeriod.Amount085SKC, StrSubstNo(PeriodAmountLbl, LineNo));
        TempPeriod.Reset();
    end;

    local procedure SumAmounts(var TempPeriod: Record DynDeferralAnalysis085SKC temporary): Decimal
    var
        Total: Decimal;
    begin
        TempPeriod.Reset();
        if TempPeriod.FindSet() then
            repeat
                Total += TempPeriod.Amount085SKC;
            until TempPeriod.Next() = 0;
        exit(Total);
    end;

    local procedure SumAmountsBefore(var TempPeriod: Record DynDeferralAnalysis085SKC temporary; LineNo: Integer): Decimal
    var
        Total: Decimal;
    begin
        TempPeriod.Reset();
        TempPeriod.SetFilter(LineNo085SKC, '<%1', LineNo);
        if TempPeriod.FindSet() then
            repeat
                Total += TempPeriod.Amount085SKC;
            until TempPeriod.Next() = 0;
        TempPeriod.Reset();
        exit(Total);
    end;
}
