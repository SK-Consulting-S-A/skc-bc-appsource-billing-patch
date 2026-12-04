namespace SKC.Subscription.Test;

using SKC.Subscription;
using System.TestLibraries.Utilities;

/// <summary>
/// Tests DeviationExceedsTolerance of codeunit SubBillExpectedCalc085SKC: the tolerance is
/// the larger of an absolute amount and a percentage of the expected value, and only a
/// deviation strictly above it counts.
/// </summary>
codeunit 50101 DeviationToleranceTst085SKC
{
    Subtype = Test;
    TestPermissions = Disabled;

    var
        Assert: Codeunit "Library Assert";
        ExpectedCalc: Codeunit SubBillExpectedCalc085SKC;

    [Test]
    procedure AmountToleranceBoundary()
    begin
        // [SCENARIO] With only an amount tolerance, a deviation equal to it is accepted and anything above is not.
        // [GIVEN] An expected value of 100 and an amount tolerance of 1
        // [WHEN] Actual values around the tolerance are checked
        // [THEN] Up to and including 1 is within tolerance, more than 1 exceeds it, in both directions
        Assert.IsFalse(ExpectedCalc.DeviationExceedsTolerance(100, 100.5, 1, 0), '0.5 above');
        Assert.IsFalse(ExpectedCalc.DeviationExceedsTolerance(100, 101, 1, 0), 'Exactly 1 above');
        Assert.IsFalse(ExpectedCalc.DeviationExceedsTolerance(100, 99, 1, 0), 'Exactly 1 below');
        Assert.IsTrue(ExpectedCalc.DeviationExceedsTolerance(100, 101.01, 1, 0), '1.01 above');
        Assert.IsTrue(ExpectedCalc.DeviationExceedsTolerance(100, 98.99, 1, 0), '1.01 below');
    end;

    [Test]
    procedure PercentToleranceBoundary()
    begin
        // [SCENARIO] With a percentage tolerance larger than the amount tolerance, the percentage applies.
        // [GIVEN] An expected value of 10000, an amount tolerance of 1 and a percentage tolerance of 2 (= 200)
        // [WHEN] Actual values around 200 of deviation are checked
        // [THEN] Up to and including 200 is within tolerance, more than 200 exceeds it
        Assert.IsFalse(ExpectedCalc.DeviationExceedsTolerance(10000, 10150, 1, 2), '150 above');
        Assert.IsFalse(ExpectedCalc.DeviationExceedsTolerance(10000, 10200, 1, 2), 'Exactly 200 above');
        Assert.IsFalse(ExpectedCalc.DeviationExceedsTolerance(10000, 9800, 1, 2), 'Exactly 200 below');
        Assert.IsTrue(ExpectedCalc.DeviationExceedsTolerance(10000, 10200.01, 1, 2), '200.01 above');
        Assert.IsTrue(ExpectedCalc.DeviationExceedsTolerance(10000, 9799.99, 1, 2), '200.01 below');
    end;

    [Test]
    procedure LargerOfAmountAndPercentApplies()
    begin
        // [SCENARIO] On a small value the amount tolerance is larger than the percentage and therefore applies.
        // [GIVEN] An expected value of 10, an amount tolerance of 5 and a percentage tolerance of 10 (= 1)
        // [WHEN] Actual values around 5 of deviation are checked
        // [THEN] The amount tolerance of 5 is used
        Assert.IsFalse(ExpectedCalc.DeviationExceedsTolerance(10, 12, 5, 10), '2 above, more than the percentage');
        Assert.IsFalse(ExpectedCalc.DeviationExceedsTolerance(10, 15, 5, 10), 'Exactly 5 above');
        Assert.IsTrue(ExpectedCalc.DeviationExceedsTolerance(10, 15.01, 5, 10), '5.01 above');
    end;

    [Test]
    procedure NegativeValuesAndTolerancesUseAbsoluteSize()
    begin
        // [SCENARIO] Credit amounts and tolerances entered with a minus sign are judged by their absolute size.
        // [GIVEN] An expected value of -1000 and a percentage tolerance of 2 (= 20)
        // [WHEN] Actual values around 20 of deviation are checked
        // [THEN] The tolerance is 20 in both directions
        Assert.IsFalse(ExpectedCalc.DeviationExceedsTolerance(-1000, -1020, 0, 2), 'Exactly 20 more negative');
        Assert.IsFalse(ExpectedCalc.DeviationExceedsTolerance(-1000, -980, 0, 2), 'Exactly 20 less negative');
        Assert.IsTrue(ExpectedCalc.DeviationExceedsTolerance(-1000, -1020.01, 0, 2), '20.01 more negative');

        // [GIVEN] Negative tolerance inputs
        // [THEN] They count as their absolute value
        Assert.IsFalse(ExpectedCalc.DeviationExceedsTolerance(100, 101, -1, 0), 'Negative amount tolerance');
        Assert.IsFalse(ExpectedCalc.DeviationExceedsTolerance(1000, 1020, 0, -2), 'Negative percentage tolerance');
        Assert.IsTrue(ExpectedCalc.DeviationExceedsTolerance(1000, 1020.01, 0, -2), 'Above negative percentage tolerance');
    end;

    [Test]
    procedure ZeroToleranceFlagsAnyDifference()
    begin
        // [SCENARIO] Without any tolerance, only an exact match is accepted.
        // [GIVEN] No amount and no percentage tolerance
        // [WHEN] Equal and slightly different values are checked
        // [THEN] Equal values pass and the smallest difference exceeds the tolerance
        Assert.IsFalse(ExpectedCalc.DeviationExceedsTolerance(250, 250, 0, 0), 'Equal values');
        Assert.IsTrue(ExpectedCalc.DeviationExceedsTolerance(250, 250.01, 0, 0), '0.01 above');
        Assert.IsFalse(ExpectedCalc.DeviationExceedsTolerance(0, 0, 0, 0), 'Both zero');
        Assert.IsTrue(ExpectedCalc.DeviationExceedsTolerance(0, 0.01, 0, 50), 'Percentage of zero is zero');
    end;
}
