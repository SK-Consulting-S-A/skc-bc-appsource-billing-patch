namespace SKC.Subscription;

using Microsoft.Finance.Currency;
using Microsoft.Sales.Document;
using Microsoft.SubscriptionBilling;

codeunit 70631064 InterimBillingMgmt085SKC
{
    Access = Internal;
    Permissions =
        tabledata "Billing Line" = RIM,
        tabledata "Billing Line Archive" = R,
        tabledata "Billing Template" = RIM,
        tabledata "Cust. Sub. Contract Line" = R,
        tabledata "Customer Subscription Contract" = R,
        tabledata SubQuantityHistory085SKC = RIM,
        tabledata "Subscription Header" = R,
        tabledata "Subscription Line" = R;

    var
        FromDateFilter: Date;
        ToDateFilter: Date;
        InterimTemplateCodeTok: Label 'SKC-INTERIM', Locked = true;
        InterimTemplateDescTok: Label 'Interim billing (quantity changes) - no proposals', Locked = true;
        InterimNoContractTok: Label 'INTERIM-ONLY', Locked = true;
        BillingLinesCreatedMsg: Label '%1 interim billing line(s) created for contract %2. Use "Create Documents" in Recurring Billing to generate the invoice.', Comment = '%1 = Line count, %2 = Contract No.';
        BillingLinesCreatedWithSkipsMsg: Label '%1 interim billing line(s) created for contract %2. %3 change(s) were skipped because no reliable pro-rata rate could be derived. Use "Create Documents" in Recurring Billing to generate the invoice.', Comment = '%1 = Line count, %2 = Contract No., %3 = Skipped count';
        CannotComputeProRataMsg: Label 'Subscription %1: no reliable pro-rata rate could be derived for the quantity change on %2, so no interim billing line was created. Check the Billing Base Period, Billing Rhythm and Price on the subscription line.', Comment = '%1 = Subscription No., %2 = Change Date';
        InterimDescriptionTxt: Label 'Interim: %1 %2->%3', Comment = '%1 = Subscription line description, %2 = Old quantity, %3 = New quantity';
        NoBillingArchiveMsg: Label 'Subscription %1 has never been billed. Cannot calculate pro-rata for quantity change on %2.', Comment = '%1 = Subscription No., %2 = Change Date';
        NoUnbilledChangesMsg: Label 'No unbilled quantity changes found for contract %1.', Comment = '%1 = Contract No.';
        UnbilledChangesExistErr: Label 'Unbilled quantity changes exist for Subscription %1. Run "Create Interim Billing" on contract %2 before creating the regular billing proposal.', Comment = '%1 = Subscription No., %2 = Contract No.';
        BilledByRegularBillingTok: Label 'Billed by regular billing', Locked = true;

    procedure HasUnbilledChangesForContract(ContractNo: Code[20]): Boolean
    var
        ContractLine: Record "Cust. Sub. Contract Line";
        QtyHistory: Record SubQuantityHistory085SKC;
    begin
        ContractLine.SetRange("Subscription Contract No.", ContractNo);
        ContractLine.SetFilter("Subscription Header No.", '<>%1', '');
        if ContractLine.FindSet() then
            repeat
                QtyHistory.SetRange(SubscriptionHeaderNo085SKC, ContractLine."Subscription Header No.");
                QtyHistory.SetRange(InterimBilled085SKC, false);
                QtyHistory.SetRange(BillingLineEntryNo085SKC, 0);
                if not QtyHistory.IsEmpty() then
                    exit(true);
            until ContractLine.Next() = 0;
        exit(false);
    end;

    // --- Event Subscribers ---

    procedure IsInterimBillingEnabled(): Boolean
    var
        Setup: Record "Subscription Contract Setup";
    begin
        exit(Setup.Get() and Setup.EnableInterimBilling085SKC);
    end;

    procedure ProcessContract(CustomerContract: Record "Customer Subscription Contract")
    begin
        ProcessContractWithDates(CustomerContract, 0D, 0D);
    end;

    procedure ProcessContractWithDates(CustomerContract: Record "Customer Subscription Contract"; NewFromDate: Date; NewToDate: Date)
    var
        BillingLine: Record "Billing Line";
        ContractLine: Record "Cust. Sub. Contract Line";
        QtyHistory: Record SubQuantityHistory085SKC;
        SubLine: Record "Subscription Line";
        ExpectedCalc: Codeunit SubBillExpectedCalc085SKC;
        BillingFrom: Date;
        BillingTo: Date;
        WindowFrom: Date;
        WindowTo: Date;
        DeltaAmount: Decimal;
        ProRataUnitPrice: Decimal;
        LineCount: Integer;
        PendingEntryNo: Integer;
        InterimTemplateCode: Code[20];
        SkippedCount: Integer;
        PendingEntryNos: List of [Integer];
    begin
        FromDateFilter := NewFromDate;
        ToDateFilter := NewToDate;
        InterimTemplateCode := EnsureInterimTemplate();

        ContractLine.SetRange("Subscription Contract No.", CustomerContract."No.");
        ContractLine.SetFilter("Subscription Header No.", '<>%1', '');
        if not ContractLine.FindSet() then begin
            Message(NoUnbilledChangesMsg, CustomerContract."No.");
            exit;
        end;

        repeat
            if not SubLine.Get(ContractLine."Subscription Line Entry No.") then
                SubLine.Init();

            // The entry numbers are collected before anything is written. Writing
            // Billing Line Entry No. is what removes a row from this very selection,
            // so modifying it while iterating the filtered set left the link unset -
            // and the "already interim billed" guard keys on that field, so a re-run
            // created duplicate interim lines.
            CollectUnbilledChanges(ContractLine."Subscription Header No.", PendingEntryNos);

            foreach PendingEntryNo in PendingEntryNos do begin
                if not QtyHistory.Get(PendingEntryNo) then
                    continue;
                if QtyHistory.DeltaQuantity085SKC = 0 then
                    continue;
                if IsBilledByRegularBilling(QtyHistory) then
                    continue;
                if ChangeIsAheadOfBilling(QtyHistory) then begin
                    MarkBilledByRegularBilling(QtyHistory.EntryNo085SKC);
                    continue;
                end;
                if not FindBillingPeriod(SubLine, QtyHistory.ChangeDate085SKC, BillingFrom, BillingTo) then begin
                    Message(NoBillingArchiveMsg, QtyHistory.SubscriptionHeaderNo085SKC, QtyHistory.ChangeDate085SKC);
                    continue;
                end;

                WindowFrom := QtyHistory.ChangeDate085SKC;
                if WindowFrom < BillingFrom then
                    WindowFrom := BillingFrom;
                WindowTo := BillingTo;

                // Derive the rate from the shared calculation so the
                // rhythm-to-base-period ratio is honoured. Reading
                // "Calculation Base Amount" directly charges a single base
                // period regardless of how much of the term remains, which
                // under-bills every line whose rhythm exceeds its base period
                // (a monthly price billed annually being the common case).
                if not ExpectedCalc.ProRataUnitPriceForWindow(
                        SubLine, BillingFrom, BillingTo, WindowFrom, WindowTo, ProRataUnitPrice)
                then begin
                    Message(CannotComputeProRataMsg,
                        QtyHistory.SubscriptionHeaderNo085SKC, QtyHistory.ChangeDate085SKC);
                    SkippedCount += 1;
                    continue;
                end;

                DeltaAmount := ProRataUnitPrice * QtyHistory.DeltaQuantity085SKC;

                Clear(BillingLine);
                BillingLine."User ID" := CopyStr(UserId(), 1, MaxStrLen(BillingLine."User ID"));
                BillingLine.Partner := BillingLine.Partner::Customer;
                BillingLine."Partner No." := CustomerContract."Sell-to Customer No.";
                BillingLine."Subscription Contract No." := CustomerContract."No.";
                BillingLine."Subscription Contract Line No." := ContractLine."Line No.";
                BillingLine."Subscription Header No." := SubLine."Subscription Header No.";
                BillingLine."Subscription Line Entry No." := SubLine."Entry No.";
                BillingLine."Subscription Line Description" :=
                    CopyStr(
                        StrSubstNo(InterimDescriptionTxt,
                            SubLine.Description,
                            Format(QtyHistory.OldQuantity085SKC, 0, '<Integer>'),
                            Format(QtyHistory.NewQuantity085SKC, 0, '<Integer>')),
                        1, MaxStrLen(BillingLine."Subscription Line Description"));
                BillingLine."Subscription Line Start Date" := SubLine."Subscription Line Start Date";
                BillingLine."Subscription Line End Date" := SubLine."Subscription Line End Date";
                BillingLine."Service Object Quantity" := Abs(QtyHistory.DeltaQuantity085SKC);
                BillingLine."Billing from" := WindowFrom;
                BillingLine."Billing to" := WindowTo;
                BillingLine."Billing Template Code" := InterimTemplateCode;
                BillingLine.Amount := DeltaAmount;
                BillingLine."Unit Price" := ProRataUnitPrice;
                BillingLine."Billing Rhythm" := SubLine."Billing Rhythm";
                BillingLine."Currency Code" := SubLine."Currency Code";
                BillingLine."Discount %" := SubLine."Discount %";
                BillingLine.Discount := SubLine.Discount;
                BillingLine.InterimBilling085SKC := true;
                BillingLine.Insert(true);

                QtyHistory.BillingLineEntryNo085SKC := BillingLine."Entry No.";
                QtyHistory.Modify(false);
                LineCount += 1;
            end;
        until ContractLine.Next() = 0;

        if LineCount = 0 then
            Message(NoUnbilledChangesMsg, CustomerContract."No.")
        else
            if SkippedCount > 0 then
                Message(BillingLinesCreatedWithSkipsMsg, LineCount, CustomerContract."No.", SkippedCount)
            else
                Message(BillingLinesCreatedMsg, LineCount, CustomerContract."No.");
    end;

    /// <summary>
    /// Snapshots the quantity history rows still awaiting interim billing for one
    /// subscription, as primary keys rather than a live filtered cursor.
    /// </summary>
    local procedure CollectUnbilledChanges(SubscriptionHeaderNo: Code[20]; var EntryNos: List of [Integer])
    var
        QtyHistory: Record SubQuantityHistory085SKC;
    begin
        Clear(EntryNos);
        QtyHistory.SetRange(SubscriptionHeaderNo085SKC, SubscriptionHeaderNo);
        QtyHistory.SetRange(InterimBilled085SKC, false);
        QtyHistory.SetRange(BillingLineEntryNo085SKC, 0);
        if FromDateFilter <> 0D then
            QtyHistory.SetFilter(ChangeDate085SKC, '>=%1', FromDateFilter);
        if ToDateFilter <> 0D then
            if FromDateFilter <> 0D then
                QtyHistory.SetFilter(ChangeDate085SKC, '>=%1&<=%2', FromDateFilter, ToDateFilter)
            else
                QtyHistory.SetFilter(ChangeDate085SKC, '<=%1', ToDateFilter);
        QtyHistory.SetLoadFields(EntryNo085SKC);
        if QtyHistory.FindSet() then
            repeat
                EntryNos.Add(QtyHistory.EntryNo085SKC);
            until QtyHistory.Next() = 0;
    end;

    /// <summary>
    /// Keeps an interim charge billing only the quantity that was added.
    ///
    /// Codeunit 8060 builds the sales line with
    /// <c>SalesLine.Validate(Quantity, GetSign() * ServiceObject.Quantity)</c>, so
    /// it takes the subscription's current quantity and recomputes the amount from
    /// it. For an interim charge that is wrong twice over: the pre-existing
    /// quantity is billed a second time for the remainder of a period it was
    /// already paid for, and the amount calculated by interim billing is discarded.
    ///
    /// Several billing lines for one subscription line are aggregated into a single
    /// temporary line with their unit prices summed. When they share one seat delta,
    /// that delta is the quantity; when the deltas differ, the line becomes one lump sum
    /// of the actual interim amounts. Aggregates that are not purely the open interim
    /// lines are left to standard behaviour.
    /// </summary>
    [EventSubscriber(ObjectType::Codeunit, Codeunit::"Create Billing Documents", 'OnBeforeInsertSalesLineFromContractLine', '', false, false)]
    local procedure PreserveInterimQuantityOnBeforeInsertSalesLine(var SalesLine: Record "Sales Line"; var TempBillingLine: Record "Billing Line" temporary)
    var
        BillingLine: Record "Billing Line";
        Currency: Record Currency;
        DesiredQty: Decimal;
        InterimAmount: Decimal;
        LineQty: Decimal;
        UnitPrice: Decimal;
        MixedQuantities: Boolean;
        Sign: Integer;
    begin
        if not IsInterimBillingEnabled() then
            exit;

        // The lines being invoiced are still open here: the document number is stamped
        // on them only after the sales line has been inserted.
        BillingLine.SetRange("Subscription Contract No.", TempBillingLine."Subscription Contract No.");
        BillingLine.SetRange("Subscription Line Entry No.", TempBillingLine."Subscription Line Entry No.");
        BillingLine.SetRange(Rebilling, TempBillingLine.Rebilling);
        BillingLine.SetRange("Document No.", '');
        BillingLine.SetRange(InterimBilling085SKC, true);
        if not BillingLine.FindSet() then
            exit;
        repeat
            LineQty := Abs(BillingLine."Service Object Quantity");
            if DesiredQty = 0 then
                DesiredQty := LineQty
            else
                if LineQty <> DesiredQty then
                    MixedQuantities := true;
            InterimAmount += BillingLine.Amount;
        until BillingLine.Next() = 0;
        // Only an aggregate made purely of the open interim lines is reshaped.
        if Abs(InterimAmount - TempBillingLine.Amount) > 0.01 then
            exit;
        if DesiredQty = 0 then
            exit;

        // Standard sums the unit prices of the aggregated lines. With one seat delta that
        // delta is the quantity; with different deltas no single quantity fits, so the
        // line becomes one lump sum of the actual interim amounts.
        UnitPrice := SalesLine."Unit Price";
        if MixedQuantities then begin
            if TempBillingLine."Unit Price" = 0 then
                exit;
            Currency.Initialize(SalesLine."Currency Code");
            UnitPrice := Round(UnitPrice * Abs(InterimAmount) / TempBillingLine."Unit Price", Currency."Unit-Amount Rounding Precision");
            DesiredQty := 1;
        end;

        // GetSign on Billing Line is internal, so the direction already applied by
        // standard code is reused rather than recomputed.
        Sign := 1;
        if SalesLine.Quantity < 0 then
            Sign := -1;
        if SalesLine.Quantity <> Sign * DesiredQty then
            SalesLine.Validate(Quantity, Sign * DesiredQty);
        // Validating Quantity re-runs price and discount calculation; put back what billing decided.
        SalesLine."Unit Price" := UnitPrice;
        SalesLine.Validate("Line Discount %", TempBillingLine."Discount %");
    end;

    /// <summary>
    /// Interim billing lines carry their own billing template. Without one, deleting the draft
    /// invoice made Subscription Billing reset Next Billing Date to the interim window start and
    /// delete the lines; with a template the lines are released like proposal lines. The
    /// template's filter matches no contract, so a proposal run on it creates nothing.
    /// </summary>
    local procedure EnsureInterimTemplate(): Code[20]
    var
        BillingTemplate: Record "Billing Template";
        CustomerContract: Record "Customer Subscription Contract";
        OutStr: OutStream;
    begin
        if BillingTemplate.Get(InterimTemplateCodeTok) then
            exit(BillingTemplate.Code);
        BillingTemplate.Init();
        BillingTemplate.Code := InterimTemplateCodeTok;
        BillingTemplate.Description := CopyStr(InterimTemplateDescTok, 1, MaxStrLen(BillingTemplate.Description));
        BillingTemplate.Partner := BillingTemplate.Partner::Customer;
        CustomerContract.SetRange("No.", InterimNoContractTok);
        BillingTemplate."Filter".CreateOutStream(OutStr, TextEncoding::UTF8);
        OutStr.WriteText(CustomerContract.GetView(false));
        BillingTemplate.Insert(false);
        exit(BillingTemplate.Code);
    end;

    local procedure FindBillingPeriod(SubLine: Record "Subscription Line"; ChangeDate: Date; var BillingFrom: Date; var BillingTo: Date): Boolean
    var
        BillingLineArchive: Record "Billing Line Archive";
        BestBillingFrom: Date;
        BestBillingTo: Date;
    begin
        BillingFrom := 0D;
        BillingTo := 0D;

        // Only an invoice establishes a period that was actually charged, and only if a
        // credit memo has not since reversed it. A subscription that was invoiced, credited
        // and re-invoiced on a corrected period carries archive rows for both periods, and
        // taking the first would price the interim charge against a period the customer was
        // refunded for. Zero-length periods occur as migration artifacts and would make day
        // weighting meaningless. Where several periods still net to a charge, the latest wins.
        BillingLineArchive.SetRange("Subscription Header No.", SubLine."Subscription Header No.");
        BillingLineArchive.SetRange("Subscription Line Entry No.", SubLine."Entry No.");
        BillingLineArchive.SetRange(Partner, BillingLineArchive.Partner::Customer);
        BillingLineArchive.SetRange("Document Type", BillingLineArchive."Document Type"::Invoice);
        BillingLineArchive.SetFilter("Billing from", '<=%1', ChangeDate);
        BillingLineArchive.SetFilter("Billing to", '>=%1', ChangeDate);
        if BillingLineArchive.FindSet() then
            repeat
                if BillingLineArchive."Billing to" > BillingLineArchive."Billing from" then
                    if BillingLineArchive."Billing to" > BestBillingTo then
                        if IsPeriodNetBilled(SubLine, BillingLineArchive."Billing from", BillingLineArchive."Billing to") then begin
                            BestBillingFrom := BillingLineArchive."Billing from";
                            BestBillingTo := BillingLineArchive."Billing to";
                        end;
            until BillingLineArchive.Next() = 0;

        if BestBillingTo <> 0D then begin
            BillingFrom := BestBillingFrom;
            BillingTo := BestBillingTo;
            exit(true);
        end;

        if SubLine."Next Billing Date" > ChangeDate then begin
            BillingFrom := ChangeDate;
            BillingTo := SubLine."Next Billing Date" - 1;
            CapAtLaterBilledPeriod(SubLine, ChangeDate, BillingTo);
            exit(true);
        end;

        exit(false);
    end;

    /// <summary>
    /// With no invoice covering the change date the window falls back to the day before
    /// Next Billing Date. A later period may already have been invoiced (a yearly renewal
    /// raised after the change), and charging the delta up to Next Billing Date would bill
    /// that period a second time. The window therefore stops the day before the first
    /// later period that still nets to a charge.
    /// </summary>
    local procedure CapAtLaterBilledPeriod(SubLine: Record "Subscription Line"; ChangeDate: Date; var BillingTo: Date)
    var
        BillingLineArchive: Record "Billing Line Archive";
    begin
        BillingLineArchive.SetRange("Subscription Header No.", SubLine."Subscription Header No.");
        BillingLineArchive.SetRange("Subscription Line Entry No.", SubLine."Entry No.");
        BillingLineArchive.SetRange(Partner, BillingLineArchive.Partner::Customer);
        BillingLineArchive.SetRange("Document Type", BillingLineArchive."Document Type"::Invoice);
        BillingLineArchive.SetFilter("Billing from", '>%1&<=%2', ChangeDate, BillingTo);
        if BillingLineArchive.FindSet() then
            repeat
                if BillingLineArchive."Billing to" > BillingLineArchive."Billing from" then
                    if BillingLineArchive."Billing from" - 1 < BillingTo then
                        if IsPeriodNetBilled(SubLine, BillingLineArchive."Billing from", BillingLineArchive."Billing to") then
                            BillingTo := BillingLineArchive."Billing from" - 1;
            until BillingLineArchive.Next() = 0;
    end;

    /// <summary>
    /// True when invoices for this exact period still exceed the credit memos against it.
    /// A period that nets to zero was invoiced and then fully reversed, so it must not be
    /// used as the basis for a pro-rata rate.
    /// </summary>
    local procedure IsPeriodNetBilled(SubLine: Record "Subscription Line"; PeriodFrom: Date; PeriodTo: Date): Boolean
    var
        BillingLineArchive: Record "Billing Line Archive";
        NetBilled: Decimal;
    begin
        BillingLineArchive.SetRange("Subscription Header No.", SubLine."Subscription Header No.");
        BillingLineArchive.SetRange("Subscription Line Entry No.", SubLine."Entry No.");
        BillingLineArchive.SetRange(Partner, BillingLineArchive.Partner::Customer);
        BillingLineArchive.SetRange("Billing from", PeriodFrom);
        BillingLineArchive.SetRange("Billing to", PeriodTo);
        // Credit-memo rows carry either sign: a standard corrective credit memo archives a
        // negative amount, a reconstructed one the positive document amount. Both reverse.
        if BillingLineArchive.FindSet() then
            repeat
                if BillingLineArchive."Document Type" = BillingLineArchive."Document Type"::Invoice then
                    NetBilled += BillingLineArchive.Amount
                else
                    NetBilled -= Abs(BillingLineArchive.Amount);
            until BillingLineArchive.Next() = 0;
        exit(NetBilled > 0);
    end;

    procedure HasUnbilledChangesForContract(ContractNo: Code[20]): Boolean
    var
        ContractLine: Record "Cust. Sub. Contract Line";
        QtyHistory: Record SubQuantityHistory085SKC;
    begin
        ContractLine.SetRange("Subscription Contract No.", ContractNo);
        ContractLine.SetFilter("Subscription Header No.", '<>%1', '');
        if ContractLine.FindSet() then
            repeat
                QtyHistory.SetRange(SubscriptionHeaderNo085SKC, ContractLine."Subscription Header No.");
                QtyHistory.SetRange(InterimBilled085SKC, false);
                QtyHistory.SetRange(BillingLineEntryNo085SKC, 0);
                if QtyHistory.FindSet() then
                    repeat
                        if not IsBilledByRegularBilling(QtyHistory) then
                            if not ChangeIsAheadOfBilling(QtyHistory) then
                                exit(true);
                    until QtyHistory.Next() = 0;
            until ContractLine.Next() = 0;
        exit(false);
    end;

    /// <summary>
    /// True when the change takes effect on or after the next billing date of every open
    /// customer line of the subscription. No billed period contains it, so there is nothing
    /// to pro-rate, and the next regular invoice bills the new quantity anyway. Left as an
    /// interim row it could never be billed and would block every proposal on the contract.
    /// </summary>
    local procedure ChangeIsAheadOfBilling(QtyHistory: Record SubQuantityHistory085SKC): Boolean
    var
        SubLine: Record "Subscription Line";
        LineFound: Boolean;
    begin
        SubLine.SetRange("Subscription Header No.", QtyHistory.SubscriptionHeaderNo085SKC);
        SubLine.SetRange(Partner, SubLine.Partner::Customer);
        SubLine.SetRange(Closed, false);
        SubLine.SetLoadFields("Next Billing Date");
        if SubLine.FindSet() then
            repeat
                if (SubLine."Next Billing Date" = 0D) or (SubLine."Next Billing Date" > QtyHistory.ChangeDate085SKC) then
                    exit(false);
                LineFound := true;
            until SubLine.Next() = 0;
        exit(LineFound);
    end;

    local procedure IsBilledByRegularBilling(QtyHistory: Record SubQuantityHistory085SKC): Boolean
    var
        ReasonText: Text;
    begin
        ReasonText := QtyHistory.Reason085SKC;
        exit(ReasonText.Contains(BilledByRegularBillingTok));
    end;

    local procedure MarkBilledByRegularBilling(EntryNo: Integer)
    var
        QtyHistory: Record SubQuantityHistory085SKC;
    begin
        if not QtyHistory.Get(EntryNo) then
            exit;
        QtyHistory.Reason085SKC := CopyStr(
            DelChr(BilledByRegularBillingTok + ' - ' + QtyHistory.Reason085SKC, '>', ' - '),
            1, MaxStrLen(QtyHistory.Reason085SKC));
        QtyHistory.Modify(false);
    end;

    // --- Event Subscribers ---

    procedure IsInterimBillingEnabled(): Boolean
    var
        Setup: Record "Subscription Contract Setup";
    begin
        exit(Setup.Get() and Setup.EnableInterimBilling085SKC);
    end;

    [EventSubscriber(ObjectType::Codeunit, Codeunit::"Sales Documents", 'OnAfterInsertBillingLineArchiveOnMoveBillingLineToBillingLineArchive', '', false, false)]
    local procedure OnAfterArchiveBillingLine(var BillingLineArchive: Record "Billing Line Archive"; BillingLine: Record "Billing Line")
    var
        QtyHistory: Record SubQuantityHistory085SKC;
    begin
        if not IsInterimBillingEnabled() then
            exit;
        QtyHistory.SetRange(BillingLineEntryNo085SKC, BillingLine."Entry No.");
        QtyHistory.SetRange(InterimBilled085SKC, false);
        if QtyHistory.FindSet(true) then
            repeat
                QtyHistory.InterimBilled085SKC := true;
                QtyHistory.InterimBillingDate085SKC := Today();
                QtyHistory.InterimDocNo085SKC := BillingLineArchive."Document No.";
                QtyHistory.Modify(false);
            until QtyHistory.Next() = 0;
    end;

    [EventSubscriber(ObjectType::Table, Database::"Billing Line", 'OnBeforeDeleteEvent', '', false, false)]
    local procedure OnBeforeDeleteBillingLine(var Rec: Record "Billing Line"; RunTrigger: Boolean)
    var
        QtyHistory: Record SubQuantityHistory085SKC;
    begin
        if Rec.IsTemporary() then
            exit;
        if not IsInterimBillingEnabled() then
            exit;
        QtyHistory.SetRange(BillingLineEntryNo085SKC, Rec."Entry No.");
        QtyHistory.SetRange(InterimBilled085SKC, false);
        if QtyHistory.FindSet(true) then
            repeat
                QtyHistory.BillingLineEntryNo085SKC := 0;
                QtyHistory.Modify(false);
            until QtyHistory.Next() = 0;
    end;

    [EventSubscriber(ObjectType::Codeunit, Codeunit::"Billing Proposal", 'OnBeforeProcessContractSubscriptionLines', '', false, false)]
    local procedure OnBeforeProcessContractSubLines(var SubscriptionLine: Record "Subscription Line"; BillingDate: Date; BillingToDate: Date; BillingRhythmFilterText: Text; BillingTemplate: Record "Billing Template")
    var
        ContractLine: Record "Cust. Sub. Contract Line";
        QtyHistory: Record SubQuantityHistory085SKC;
        ContractNo: Code[20];
        AheadEntryNo: Integer;
        AheadEntryNos: List of [Integer];
    begin
        if not IsInterimBillingEnabled() then
            exit;

        ContractNo := CopyStr(SubscriptionLine.GetFilter("Subscription Contract No."), 1, MaxStrLen(ContractNo));
        if ContractNo = '' then
            exit;

        ContractLine.SetRange("Subscription Contract No.", ContractNo);
        ContractLine.SetFilter("Subscription Header No.", '<>%1', '');
        if ContractLine.FindSet() then
            repeat
                Clear(AheadEntryNos);
                QtyHistory.SetRange(SubscriptionHeaderNo085SKC, ContractLine."Subscription Header No.");
                QtyHistory.SetRange(InterimBilled085SKC, false);
                QtyHistory.SetRange(BillingLineEntryNo085SKC, 0);
                if QtyHistory.FindSet() then
                    repeat
                        if not IsBilledByRegularBilling(QtyHistory) then
                            if ChangeIsAheadOfBilling(QtyHistory) then
                                AheadEntryNos.Add(QtyHistory.EntryNo085SKC)
                            else
                                Error(UnbilledChangesExistErr,
                                    ContractLine."Subscription Header No.",
                                    ContractNo);
                    until QtyHistory.Next() = 0;
                foreach AheadEntryNo in AheadEntryNos do
                    MarkBilledByRegularBilling(AheadEntryNo);
            until ContractLine.Next() = 0;
    end;

    /// <summary>
    /// Keeps an interim charge billing only the quantity that was added.
    ///
    /// Codeunit 8060 builds the sales line with
    /// <c>SalesLine.Validate(Quantity, GetSign() * ServiceObject.Quantity)</c>, so
    /// it takes the subscription's current quantity and recomputes the amount from
    /// it. For an interim charge that is wrong twice over: the pre-existing
    /// quantity is billed a second time for the remainder of a period it was
    /// already paid for, and the amount calculated by interim billing is discarded.
    ///
    /// Several billing lines for one subscription line are aggregated into a single
    /// temporary line with their unit prices summed, so the correction is applied
    /// only where the temporary line stands for exactly one billing line and that
    /// line is an interim charge. Anything aggregated is left to standard behaviour
    /// rather than guessed at.
    /// </summary>
    [EventSubscriber(ObjectType::Codeunit, Codeunit::"Create Billing Documents", 'OnBeforeInsertSalesLineFromContractLine', '', false, false)]
    local procedure PreserveInterimQuantityOnBeforeInsertSalesLine(var SalesLine: Record "Sales Line"; var TempBillingLine: Record "Billing Line" temporary)
    var
        BillingLine: Record "Billing Line";
        Sign: Integer;
    begin
        if not IsInterimBillingEnabled() then
            exit;

        BillingLine.SetRange("Subscription Contract No.", TempBillingLine."Subscription Contract No.");
        BillingLine.SetRange("Subscription Line Entry No.", TempBillingLine."Subscription Line Entry No.");
        BillingLine.SetRange("Billing from", TempBillingLine."Billing from");
        BillingLine.SetRange("Billing to", TempBillingLine."Billing to");
        BillingLine.SetRange(Rebilling, TempBillingLine.Rebilling);
        if BillingLine.Count() <> 1 then
            exit;
        BillingLine.FindFirst();

        if not BillingLine.InterimBilling085SKC then
            exit;
        if BillingLine."Service Object Quantity" = 0 then
            exit;
        if SalesLine.Quantity = BillingLine."Service Object Quantity" then
            exit;

        // GetSign on Billing Line is internal, so the direction already applied by
        // standard code is reused rather than recomputed.
        Sign := 1;
        if SalesLine.Quantity < 0 then
            Sign := -1;
        SalesLine.Validate(Quantity, Sign * BillingLine."Service Object Quantity");
    end;
}
