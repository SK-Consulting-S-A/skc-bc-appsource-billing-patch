namespace SKC.Subscription.Test;

using Microsoft.SubscriptionBilling;
using SKC.Subscription;
using System.TestLibraries.Utilities;

/// <summary>
/// Tests the credit-memo-aware billing archive checks of codeunit SubArchiveCloseCheck085SKC:
/// IsPeriodNetBilled, IsPeriodNetBilledExcluding and GetArchiveBilledThrough.
/// </summary>
codeunit 50104 ArchiveNetBilledTst085SKC
{
    Subtype = Test;
    TestPermissions = Disabled;

    var
        Assert: Codeunit "Library Assert";
        ArchiveCloseCheck: Codeunit SubArchiveCloseCheck085SKC;
        CreditMemo1Tok: Label 'TEST-CM-1', Locked = true;
        CreditMemo2Tok: Label 'TEST-CM-2', Locked = true;
        Invoice1Tok: Label 'TEST-INV-1', Locked = true;
        Invoice2Tok: Label 'TEST-INV-2', Locked = true;

    [Test]
    procedure FullyCreditedPeriodIsNotNetBilled()
    var
        SubLineEntryNo: Integer;
    begin
        // [SCENARIO] An invoiced period that a credit memo reversed in full is no longer billed.
        SubLineEntryNo := PrepareSubLineEntryNo(1);

        // [GIVEN] An archived invoice of 1200 for the year
        InsertArchive(SubLineEntryNo, Enum::"Rec. Billing Document Type"::Invoice, Invoice1Tok, '', 20260101D, 20261231D, 1200);
        Assert.IsTrue(ArchiveCloseCheck.IsPeriodNetBilled(SubLineEntryNo, 20260101D, 20261231D), 'The invoiced period must be net billed');

        // [GIVEN] An archived credit memo of -1200 for the same period
        InsertArchive(SubLineEntryNo, Enum::"Rec. Billing Document Type"::"Credit Memo", CreditMemo1Tok, Invoice1Tok, 20260101D, 20261231D, -1200);

        // [WHEN] The period is checked
        // [THEN] It is not net billed
        Assert.IsFalse(ArchiveCloseCheck.IsPeriodNetBilled(SubLineEntryNo, 20260101D, 20261231D), 'A fully credited period must not be net billed');
    end;

    [Test]
    procedure CreditMemoArchivedWithPositiveSignAlsoReverses()
    var
        SubLineEntryNo: Integer;
    begin
        // [SCENARIO] Credit memo rows are archived with either sign; their size is what counts.
        SubLineEntryNo := PrepareSubLineEntryNo(2);

        // [GIVEN] An archived invoice of 1200 and a credit memo archived as +1200 for the same period
        InsertArchive(SubLineEntryNo, Enum::"Rec. Billing Document Type"::Invoice, Invoice1Tok, '', 20260101D, 20261231D, 1200);
        InsertArchive(SubLineEntryNo, Enum::"Rec. Billing Document Type"::"Credit Memo", CreditMemo1Tok, Invoice1Tok, 20260101D, 20261231D, 1200);

        // [WHEN] The period is checked
        // [THEN] It is not net billed
        Assert.IsFalse(ArchiveCloseCheck.IsPeriodNetBilled(SubLineEntryNo, 20260101D, 20261231D), 'A positive credit memo row must reverse the invoice');
    end;

    [Test]
    procedure PartiallyCreditedPeriodStaysNetBilled()
    var
        SubLineEntryNo: Integer;
    begin
        // [SCENARIO] A period stays billed while the invoices exceed the credit memos against it.
        SubLineEntryNo := PrepareSubLineEntryNo(3);

        // [GIVEN] An archived invoice of 1200 and a credit memo of -200 for the same period
        InsertArchive(SubLineEntryNo, Enum::"Rec. Billing Document Type"::Invoice, Invoice1Tok, '', 20260101D, 20261231D, 1200);
        InsertArchive(SubLineEntryNo, Enum::"Rec. Billing Document Type"::"Credit Memo", CreditMemo1Tok, Invoice1Tok, 20260101D, 20261231D, -200);

        // [WHEN] The period is checked
        // [THEN] It is still net billed
        Assert.IsTrue(ArchiveCloseCheck.IsPeriodNetBilled(SubLineEntryNo, 20260101D, 20261231D), 'A partially credited period must stay net billed');
    end;

    [Test]
    procedure ZeroAmountPeriodNetsByDocumentCount()
    var
        SubLineEntryNo: Integer;
    begin
        // [SCENARIO] A zero-amount period, e.g. a bundle component, counts while it was invoiced more often than credited.
        SubLineEntryNo := PrepareSubLineEntryNo(4);

        // [GIVEN] An archived invoice of 0
        InsertArchive(SubLineEntryNo, Enum::"Rec. Billing Document Type"::Invoice, Invoice1Tok, '', 20260101D, 20261231D, 0);

        // [WHEN] The period is checked
        // [THEN] It is net billed
        Assert.IsTrue(ArchiveCloseCheck.IsPeriodNetBilled(SubLineEntryNo, 20260101D, 20261231D), 'An invoiced zero-amount period must be net billed');

        // [GIVEN] An archived credit memo of 0 for the same period
        InsertArchive(SubLineEntryNo, Enum::"Rec. Billing Document Type"::"Credit Memo", CreditMemo1Tok, Invoice1Tok, 20260101D, 20261231D, 0);

        // [WHEN] The period is checked
        // [THEN] It is no longer net billed
        Assert.IsFalse(ArchiveCloseCheck.IsPeriodNetBilled(SubLineEntryNo, 20260101D, 20261231D), 'A credited zero-amount period must not be net billed');
    end;

    [Test]
    procedure BilledThroughIgnoresCreditedPeriod()
    var
        SubLineEntryNo: Integer;
    begin
        // [SCENARIO] GetArchiveBilledThrough skips a period that was credited in full and keeps the earlier uncredited one.
        SubLineEntryNo := PrepareSubLineEntryNo(5);

        // [GIVEN] Archived invoices for 2026 (1000) and 2027 (1200)
        InsertArchive(SubLineEntryNo, Enum::"Rec. Billing Document Type"::Invoice, Invoice1Tok, '', 20260101D, 20261231D, 1000);
        InsertArchive(SubLineEntryNo, Enum::"Rec. Billing Document Type"::Invoice, Invoice2Tok, '', 20270101D, 20271231D, 1200);
        Assert.AreEqual(20271231D, ArchiveCloseCheck.GetArchiveBilledThrough(SubLineEntryNo), 'Billed through before the credit memo');

        // [GIVEN] A credit memo reversing the 2027 invoice in full
        InsertArchive(SubLineEntryNo, Enum::"Rec. Billing Document Type"::"Credit Memo", CreditMemo2Tok, Invoice2Tok, 20270101D, 20271231D, -1200);

        // [WHEN] The billed-through date is read from the archive
        // [THEN] It is the end of the uncredited 2026 period
        Assert.AreEqual(20261231D, ArchiveCloseCheck.GetArchiveBilledThrough(SubLineEntryNo), 'Billed through after the credit memo');
        Assert.IsTrue(ArchiveCloseCheck.IsPeriodNetBilled(SubLineEntryNo, 20260101D, 20261231D), 'The uncredited period must stay net billed');
        Assert.IsFalse(ArchiveCloseCheck.IsPeriodNetBilled(SubLineEntryNo, 20270101D, 20271231D), 'The credited period must not be net billed');
    end;

    [Test]
    procedure BilledThroughIsBlankWhenEverythingIsCredited()
    var
        SubLineEntryNo: Integer;
    begin
        // [SCENARIO] When every invoiced period was credited in full, nothing counts as billed.
        SubLineEntryNo := PrepareSubLineEntryNo(6);

        // [GIVEN] An archived invoice for 2026 and a credit memo reversing it in full
        InsertArchive(SubLineEntryNo, Enum::"Rec. Billing Document Type"::Invoice, Invoice1Tok, '', 20260101D, 20261231D, 1200);
        InsertArchive(SubLineEntryNo, Enum::"Rec. Billing Document Type"::"Credit Memo", CreditMemo1Tok, Invoice1Tok, 20260101D, 20261231D, -1200);

        // [WHEN] The billed-through date is read from the archive
        // [THEN] It is blank
        Assert.AreEqual(0D, ArchiveCloseCheck.GetArchiveBilledThrough(SubLineEntryNo), 'Billed through when everything is credited');
    end;

    [Test]
    procedure ExcludingInvoiceAlsoExcludesItsCreditMemo()
    var
        SubLineEntryNo: Integer;
    begin
        // [SCENARIO] IsPeriodNetBilledExcluding leaves out an invoice and the credit memos that correct it.
        SubLineEntryNo := PrepareSubLineEntryNo(7);

        // [GIVEN] An invoice for 2026 that was credited in full, and a second invoice for the same period
        InsertArchive(SubLineEntryNo, Enum::"Rec. Billing Document Type"::Invoice, Invoice1Tok, '', 20260101D, 20261231D, 1200);
        InsertArchive(SubLineEntryNo, Enum::"Rec. Billing Document Type"::"Credit Memo", CreditMemo1Tok, Invoice1Tok, 20260101D, 20261231D, -1200);
        InsertArchive(SubLineEntryNo, Enum::"Rec. Billing Document Type"::Invoice, Invoice2Tok, '', 20260101D, 20261231D, 1200);

        // [WHEN] The period is checked with all rows, without the second invoice, and without the first invoice
        // [THEN] It is billed with all rows, not billed once the second invoice is cancelled, and billed without the first invoice and its credit memo
        Assert.IsTrue(ArchiveCloseCheck.IsPeriodNetBilledExcluding(SubLineEntryNo, 20260101D, 20261231D, ''), 'All rows');
        Assert.IsFalse(ArchiveCloseCheck.IsPeriodNetBilledExcluding(SubLineEntryNo, 20260101D, 20261231D, Invoice2Tok), 'Without the second invoice');
        Assert.IsTrue(ArchiveCloseCheck.IsPeriodNetBilledExcluding(SubLineEntryNo, 20260101D, 20261231D, Invoice1Tok), 'Without the first invoice and its credit memo');
    end;

    /// <summary>
    /// Returns a subscription line entry number reserved for one test and removes any
    /// archive rows that already use it, so each test starts from an empty archive.
    /// </summary>
    local procedure PrepareSubLineEntryNo(Offset: Integer): Integer
    var
        BillingLineArchive: Record "Billing Line Archive";
        SubLineEntryNo: Integer;
    begin
        SubLineEntryNo := 2147480000 + Offset;
        BillingLineArchive.SetRange("Subscription Line Entry No.", SubLineEntryNo);
        BillingLineArchive.DeleteAll(false);
        exit(SubLineEntryNo);
    end;

    local procedure InsertArchive(SubLineEntryNo: Integer; DocumentType: Enum "Rec. Billing Document Type"; DocumentNo: Code[20]; CorrectionDocumentNo: Code[20]; BillingFrom: Date; BillingTo: Date; LineAmount: Decimal)
    var
        BillingLineArchive: Record "Billing Line Archive";
    begin
        BillingLineArchive.Init();
        BillingLineArchive."Entry No." := 0;
        BillingLineArchive.Partner := BillingLineArchive.Partner::Customer;
        BillingLineArchive."Partner No." := 'TEST-C-1';
        BillingLineArchive."Subscription Contract No." := 'TEST-CONTRACT-1';
        BillingLineArchive."Subscription Header No." := 'TEST-SUB-1';
        BillingLineArchive."Subscription Line Entry No." := SubLineEntryNo;
        BillingLineArchive."Document Type" := DocumentType;
        BillingLineArchive."Document No." := DocumentNo;
        if CorrectionDocumentNo <> '' then begin
            BillingLineArchive."Correction Document Type" := BillingLineArchive."Correction Document Type"::Invoice;
            BillingLineArchive."Correction Document No." := CorrectionDocumentNo;
        end;
        BillingLineArchive."Billing from" := BillingFrom;
        BillingLineArchive."Billing to" := BillingTo;
        BillingLineArchive.Amount := LineAmount;
        BillingLineArchive.Insert(false);
    end;
}
