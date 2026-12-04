namespace SKC.Subscription.Test;

using SKC.Subscription;
using System.TestLibraries.Utilities;

/// <summary>
/// Tests ChangeIsInterimBillable of codeunit InterimBillingMgmt085SKC: which quantity
/// history rows interim billing invoices or credits.
/// </summary>
codeunit 50102 InterimBillableTst085SKC
{
    Subtype = Test;
    TestPermissions = Disabled;

    var
        Assert: Codeunit "Library Assert";
        InterimBillingMgmt: Codeunit InterimBillingMgmt085SKC;
        // Stamps written by the product on quantity history rows (InterimBillingMgmt085SKC).
        BilledByRegularBillingTok: Label 'Billed by regular billing', Locked = true;
        ReversedBeforeBillingTok: Label 'Reversed before billing', Locked = true;
        // Reason the manual test subscriber excludes (InterimSkipSubscrTst085SKC).
        SkippedReasonTok: Label 'TEST-ALIGN-IMPORT', Locked = true;

    [Test]
    procedure StartingQuantityIsNotInterimBillable()
    var
        QtyHistory: Record SubQuantityHistory085SKC;
    begin
        // [SCENARIO] The first quantity of a subscription is billed by its first regular invoice, not by interim billing.
        // [GIVEN] A history row from quantity 0 to 5
        MakeChange(QtyHistory, 0, 5, '');

        // [WHEN] The row is evaluated
        // [THEN] It is not interim billable
        Assert.IsFalse(InterimBillingMgmt.ChangeIsInterimBillable(QtyHistory), 'A starting quantity must not be interim billable');
    end;

    [Test]
    procedure UnchangedQuantityIsNotInterimBillable()
    var
        QtyHistory: Record SubQuantityHistory085SKC;
    begin
        // [SCENARIO] A history row without a delta is not billable.
        // [GIVEN] A history row from quantity 5 to 5
        MakeChange(QtyHistory, 5, 5, '');

        // [WHEN] The row is evaluated
        // [THEN] It is not interim billable
        Assert.IsFalse(InterimBillingMgmt.ChangeIsInterimBillable(QtyHistory), 'A row without a delta must not be interim billable');
    end;

    [Test]
    procedure QuantityIncreaseIsInterimBillable()
    var
        QtyHistory: Record SubQuantityHistory085SKC;
    begin
        // [SCENARIO] A mid-cycle quantity increase is billed through interim billing.
        // [GIVEN] A history row from quantity 5 to 8
        MakeChange(QtyHistory, 5, 8, '');

        // [WHEN] The row is evaluated
        // [THEN] It is interim billable
        Assert.IsTrue(InterimBillingMgmt.ChangeIsInterimBillable(QtyHistory), 'A quantity increase must be interim billable');
    end;

    [Test]
    procedure QuantityDecreaseIsInterimBillable()
    var
        QtyHistory: Record SubQuantityHistory085SKC;
    begin
        // [SCENARIO] A mid-cycle quantity decrease is credited through interim billing.
        // [GIVEN] A history row from quantity 8 to 5
        MakeChange(QtyHistory, 8, 5, '');

        // [WHEN] The row is evaluated
        // [THEN] It is interim billable
        Assert.IsTrue(InterimBillingMgmt.ChangeIsInterimBillable(QtyHistory), 'A quantity decrease must be interim billable');
    end;

    [Test]
    procedure ReversedBeforeBillingIsNotInterimBillable()
    var
        QtyHistory: Record SubQuantityHistory085SKC;
    begin
        // [SCENARIO] Rows that cancelled each other out before billing are not billed.
        // [GIVEN] A quantity increase stamped as reversed before billing
        MakeChange(QtyHistory, 5, 8, ReversedBeforeBillingTok);

        // [WHEN] The row is evaluated
        // [THEN] It is not interim billable
        Assert.IsFalse(InterimBillingMgmt.ChangeIsInterimBillable(QtyHistory), 'A reversed row must not be interim billable');
    end;

    [Test]
    procedure BilledByRegularBillingIsNotInterimBillable()
    var
        QtyHistory: Record SubQuantityHistory085SKC;
    begin
        // [SCENARIO] Rows left to and billed by the regular billing run are not billed again.
        // [GIVEN] A quantity increase stamped as billed by regular billing
        MakeChange(QtyHistory, 5, 8, BilledByRegularBillingTok);

        // [WHEN] The row is evaluated
        // [THEN] It is not interim billable
        Assert.IsFalse(InterimBillingMgmt.ChangeIsInterimBillable(QtyHistory), 'A row billed by regular billing must not be interim billable');

        // [GIVEN] The stamp put in front of an existing reason, as the product does
        MakeChange(QtyHistory, 5, 8, BilledByRegularBillingTok + ' - Seat added');

        // [WHEN] The row is evaluated
        // [THEN] It is still not interim billable
        Assert.IsFalse(InterimBillingMgmt.ChangeIsInterimBillable(QtyHistory), 'A stamped row with a reason must not be interim billable');
    end;

    [Test]
    procedure SubscriberCanExcludeQuantityChange()
    var
        OtherQtyHistory: Record SubQuantityHistory085SKC;
        QtyHistory: Record SubQuantityHistory085SKC;
        InterimSkipSubscr: Codeunit InterimSkipSubscrTst085SKC;
    begin
        // [SCENARIO] A subscriber to OnBeforeIncludeQuantityChange can exclude a row that passes the built-in filters.
        // [GIVEN] A quantity increase written by an alignment import, and an ordinary quantity increase
        MakeChange(QtyHistory, 5, 8, SkippedReasonTok);
        MakeChange(OtherQtyHistory, 5, 8, '');

        // [GIVEN] Without the subscriber, the import row is interim billable
        Assert.IsTrue(InterimBillingMgmt.ChangeIsInterimBillable(QtyHistory), 'Billable before the subscriber is bound');

        // [WHEN] A subscriber that skips import rows is bound
        BindSubscription(InterimSkipSubscr);

        // [THEN] The import row is excluded and the ordinary row is still billable
        Assert.IsFalse(InterimBillingMgmt.ChangeIsInterimBillable(QtyHistory), 'The subscriber must exclude the import row');
        Assert.IsTrue(InterimBillingMgmt.ChangeIsInterimBillable(OtherQtyHistory), 'The subscriber must not exclude other rows');

        // [WHEN] The subscriber is unbound again
        UnbindSubscription(InterimSkipSubscr);

        // [THEN] The import row is billable again
        Assert.IsTrue(InterimBillingMgmt.ChangeIsInterimBillable(QtyHistory), 'Billable after the subscriber is unbound');
    end;

    local procedure MakeChange(var QtyHistory: Record SubQuantityHistory085SKC; OldQuantity: Decimal; NewQuantity: Decimal; Reason: Text)
    begin
        QtyHistory.Init();
        QtyHistory.SubscriptionHeaderNo085SKC := 'TEST-SUB-1';
        QtyHistory.ChangeDate085SKC := 20260315D;
        QtyHistory.OldQuantity085SKC := OldQuantity;
        QtyHistory.NewQuantity085SKC := NewQuantity;
        QtyHistory.DeltaQuantity085SKC := NewQuantity - OldQuantity;
        QtyHistory.Reason085SKC := CopyStr(Reason, 1, MaxStrLen(QtyHistory.Reason085SKC));
    end;
}
