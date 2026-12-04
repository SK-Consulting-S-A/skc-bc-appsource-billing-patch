namespace SKC.Subscription;

using Microsoft.Finance.Currency;
using Microsoft.Sales.Document;
using Microsoft.SubscriptionBilling;

codeunit 70631064 InterimBillingMgmt085SKC
{
    Access = Public;
    Permissions =
        tabledata SubQuantityHistory085SKC = RIMD,
        tabledata "Billing Line" = RIM,
        tabledata "Billing Line Archive" = R,
        tabledata "Billing Template" = RIM,
        tabledata "Subscription Line" = RM,
        tabledata "Subscription Header" = R,
        tabledata "Customer Subscription Contract" = R,
        tabledata "Cust. Sub. Contract Line" = R;

    var
        FromDateFilter: Date;
        ToDateFilter: Date;
        InterimTemplateCodeTok: Label 'SKC-INTERIM', Locked = true;
        InterimTemplateDescTok: Label 'Interim billing (quantity changes) - no proposals', Locked = true;
        InterimNoContractTok: Label 'INTERIM-ONLY', Locked = true;
        NoUnbilledChangesMsg: Label 'No unbilled quantity changes found for contract %1.', Comment = '%1 = Contract No.';
        BillingLinesCreatedMsg: Label '%1 interim billing line(s) created for contract %2. Use "Create Documents" in Recurring Billing to generate the invoice.', Comment = '%1 = Line count, %2 = Contract No.';
        InterimDescriptionTxt: Label 'Interim: %1 %2->%3', Comment = '%1 = Subscription line description, %2 = Old quantity, %3 = New quantity';
        NoBillingArchiveMsg: Label 'Subscription %1 has never been billed. Cannot calculate pro-rata for quantity change on %2.', Comment = '%1 = Subscription No., %2 = Change Date';
        BillingLinesCreatedWithSkipsMsg: Label '%1 interim billing line(s) created for contract %2. %3 change(s) were skipped because no reliable pro-rata rate could be derived. Use "Create Documents" in Recurring Billing to generate the invoice.', Comment = '%1 = Line count, %2 = Contract No., %3 = Skipped count';
        CannotComputeProRataMsg: Label 'Subscription %1: no reliable pro-rata rate could be derived for the quantity change on %2, so no interim billing line was created. Check the Billing Base Period, Billing Rhythm and Price on the subscription line.', Comment = '%1 = Subscription No., %2 = Change Date';
        UnbilledChangesExistErr: Label 'Unbilled quantity changes exist for Subscription %1. Run "Create Interim Billing" on contract %2 before creating the regular billing proposal.', Comment = '%1 = Subscription No., %2 = Contract No.';
        BilledByRegularBillingTok: Label 'Billed by regular billing', Locked = true;
        ReversedBeforeBillingTok: Label 'Reversed before billing', Locked = true;
        ContractNotFoundErr: Label 'Customer contract %1 was not found.', Comment = '%1 = Contract No.';
        NettedUnbilledChangesMsg: Label '%1 unbilled quantity change(s) on contract %2 cancelled each other out before billing and were not invoiced.', Comment = '%1 = Change count, %2 = Contract No.';
        AheadOfBillingNoteMsg: Label 'Subscription %1: the change on %2 is on or after the next billing date, so the regular billing run bills it.', Comment = '%1 = Subscription No., %2 = Change Date';
        NoInterimLinesMsg: Label 'No open interim billing lines on contract %1. Run Create Interim Billing first.', Comment = '%1 = Contract No.';
        DocumentsCreatedMsg: Label 'Created draft document(s) %2 for contract %1. Review them, then post.', Comment = '%1 = Contract No., %2 = Document numbers';
        NoDocumentCreatedMsg: Label 'Create Documents ran for contract %1 but no document number was stamped on the interim billing lines.', Comment = '%1 = Contract No.';
        DocumentNoSeparatorTok: Label ', ', Locked = true;

    /// <summary>
    /// Creates interim billing lines for the unbilled quantity changes on a contract and
    /// shows the result to the user.
    /// </summary>
    /// <param name="CustomerContract">The customer subscription contract to process.</param>
    procedure ProcessContract(CustomerContract: Record "Customer Subscription Contract")
    var
        ResultText: Text;
    begin
        ResultText := ProcessContractWithDates(CustomerContract, 0D, 0D);
        if GuiAllowed() and (ResultText <> '') then
            Message(ResultText);
    end;

    /// <summary>
    /// Creates interim billing lines for the unbilled quantity changes on a contract without
    /// any user interaction, so it can be called from APIs and background sessions.
    /// </summary>
    /// <param name="ContractNo">The customer subscription contract number.</param>
    /// <returns>A summary of what was created or skipped.</returns>
    procedure ProcessContractNo(ContractNo: Code[20]): Text
    begin
        exit(ProcessContractNo(ContractNo, ''));
    end;

    /// <summary>
    /// Creates interim billing lines for the unbilled quantity changes on a contract, limited
    /// to one subscription when a subscription number is given, without any user interaction.
    /// </summary>
    /// <param name="ContractNo">The customer subscription contract number.</param>
    /// <param name="SubscriptionHeaderNo">The subscription to limit processing to, or blank for all subscriptions of the contract.</param>
    /// <returns>A summary of what was created or skipped.</returns>
    procedure ProcessContractNo(ContractNo: Code[20]; SubscriptionHeaderNo: Code[20]): Text
    var
        CustomerContract: Record "Customer Subscription Contract";
    begin
        if not CustomerContract.Get(ContractNo) then
            Error(ContractNotFoundErr, ContractNo);
        exit(CreateInterimBillingLines(CustomerContract, 0D, 0D, SubscriptionHeaderNo));
    end;

    /// <summary>
    /// Creates interim billing lines for the unbilled quantity changes on a contract whose
    /// change date falls inside the given range. Blank dates leave that side open.
    /// </summary>
    /// <param name="CustomerContract">The customer subscription contract to process.</param>
    /// <param name="NewFromDate">The earliest change date to include, or 0D.</param>
    /// <param name="NewToDate">The latest change date to include, or 0D.</param>
    /// <returns>A summary of what was created or skipped.</returns>
    procedure ProcessContractWithDates(CustomerContract: Record "Customer Subscription Contract"; NewFromDate: Date; NewToDate: Date): Text
    begin
        exit(CreateInterimBillingLines(CustomerContract, NewFromDate, NewToDate, ''));
    end;

    /// <summary>
    /// Creates draft documents from the open interim billing lines of a contract without any
    /// request page. Next Billing Date of every affected subscription line is restored
    /// afterwards, because an interim charge covers a period that was already invoiced and
    /// must not move the regular billing schedule.
    /// </summary>
    /// <param name="ContractNo">The customer subscription contract number.</param>
    /// <param name="SubscriptionHeaderNo">The subscription to limit document creation to, or blank for all.</param>
    /// <param name="DocumentDate">The document date, or 0D for the work date.</param>
    /// <param name="PostingDate">The posting date, or 0D for the work date.</param>
    /// <returns>A summary naming the documents that were created.</returns>
    procedure CreateInterimDocuments(ContractNo: Code[20]; SubscriptionHeaderNo: Code[20]; DocumentDate: Date; PostingDate: Date): Text
    var
        BillingLine: Record "Billing Line";
        CreatedBillingLine: Record "Billing Line";
        CustomerContract: Record "Customer Subscription Contract";
        CreateBillingDocuments: Codeunit "Create Billing Documents";
        SavedNextBillingDates: Dictionary of [Integer, Date];
        BillingLineEntryNos: List of [Integer];
        DocumentNos: List of [Code[20]];
        BillingLineEntryNo: Integer;
        DocumentNo: Code[20];
        DocumentNoList: Text;
    begin
        if not CustomerContract.Get(ContractNo) then
            Error(ContractNotFoundErr, ContractNo);
        if DocumentDate = 0D then
            DocumentDate := WorkDate();
        if PostingDate = 0D then
            PostingDate := WorkDate();

        BillingLine.SetRange(Partner, BillingLine.Partner::Customer);
        BillingLine.SetRange("Subscription Contract No.", ContractNo);
        BillingLine.SetRange("Document No.", '');
        BillingLine.SetRange(InterimBilling085SKC, true);
        if SubscriptionHeaderNo <> '' then
            BillingLine.SetRange("Subscription Header No.", SubscriptionHeaderNo);
        if BillingLine.IsEmpty() then
            exit(StrSubstNo(NoInterimLinesMsg, ContractNo));

        SnapshotNextBillingDates(BillingLine, SavedNextBillingDates, BillingLineEntryNos);

        CreateBillingDocuments.SetBillingGroupingPerContract(BillingLine.Partner::Customer);
        CreateBillingDocuments.SetDocumentDataFromRequestPage(DocumentDate, PostingDate, false, false);
        CreateBillingDocuments.SetSkipRequestPageSelection(true);
        CreateBillingDocuments.Run(BillingLine);
        RestoreNextBillingDates(SavedNextBillingDates);

        foreach BillingLineEntryNo in BillingLineEntryNos do
            if CreatedBillingLine.Get(BillingLineEntryNo) then
                if CreatedBillingLine."Document No." <> '' then
                    if not DocumentNos.Contains(CreatedBillingLine."Document No.") then
                        DocumentNos.Add(CreatedBillingLine."Document No.");
        if DocumentNos.Count() = 0 then
            exit(StrSubstNo(NoDocumentCreatedMsg, ContractNo));
        foreach DocumentNo in DocumentNos do begin
            if DocumentNoList <> '' then
                DocumentNoList += DocumentNoSeparatorTok;
            DocumentNoList += DocumentNo;
        end;
        exit(StrSubstNo(DocumentsCreatedMsg, ContractNo, DocumentNoList));
    end;

    /// <summary>
    /// True when a quantity history row is a mid-cycle change that interim billing should
    /// invoice or credit. Rows without a delta, starting-quantity rows (old quantity 0),
    /// rows that cancelled out before billing, rows left to the regular billing run and
    /// rows excluded by a subscriber to OnBeforeIncludeQuantityChange are not billable.
    /// </summary>
    /// <param name="QtyHistory">The quantity history row to test.</param>
    /// <returns>True if the row should be billed through interim billing.</returns>
    procedure ChangeIsInterimBillable(QtyHistory: Record SubQuantityHistory085SKC): Boolean
    var
        Skip: Boolean;
    begin
        if QtyHistory.DeltaQuantity085SKC = 0 then
            exit(false);
        // The first quantity of a subscription is billed by its first regular invoice.
        if QtyHistory.OldQuantity085SKC = 0 then
            exit(false);
        if QtyHistory.Reason085SKC = ReversedBeforeBillingTok then
            exit(false);
        if IsBilledByRegularBilling(QtyHistory) then
            exit(false);
        OnBeforeIncludeQuantityChange(QtyHistory, Skip);
        exit(not Skip);
    end;

    /// <summary>
    /// Drops the latest unbilled history row of the subscription when the quantity is put
    /// back to that row's old quantity on the same day, so a correction made before anyone
    /// billed it never becomes an interim invoice and a matching credit.
    /// </summary>
    internal procedure CollapseUnbilledReversal(SubscriptionHeaderNo: Code[20]; NewQuantity: Decimal): Boolean
    var
        QtyHistory: Record SubQuantityHistory085SKC;
    begin
        QtyHistory.SetRange(SubscriptionHeaderNo085SKC, SubscriptionHeaderNo);
        QtyHistory.SetRange(InterimBilled085SKC, false);
        QtyHistory.SetRange(BillingLineEntryNo085SKC, 0);
        if not QtyHistory.FindLast() then
            exit(false);
        if QtyHistory.ChangeDate085SKC <> WorkDate() then
            exit(false);
        if NewQuantity <> QtyHistory.OldQuantity085SKC then
            exit(false);
        if not ChangeIsInterimBillable(QtyHistory) then
            exit(false);
        QtyHistory.Delete(false);
        exit(true);
    end;

    local procedure CreateInterimBillingLines(CustomerContract: Record "Customer Subscription Contract"; NewFromDate: Date; NewToDate: Date; SubscriptionHeaderNo: Code[20]): Text
    var
        ContractLine: Record "Cust. Sub. Contract Line";
        SubLine: Record "Subscription Line";
        QtyHistory: Record SubQuantityHistory085SKC;
        BillingLine: Record "Billing Line";
        ExpectedCalc: Codeunit SubBillExpectedCalc085SKC;
        PendingEntryNos: List of [Integer];
        BillingFrom: Date;
        BillingTo: Date;
        WindowFrom: Date;
        WindowTo: Date;
        SavedNextBillingDate: Date;
        ProRataUnitPrice: Decimal;
        DeltaAmount: Decimal;
        LineCount: Integer;
        SkippedCount: Integer;
        NettedCount: Integer;
        PendingEntryNo: Integer;
        InterimTemplateCode: Code[20];
        SkipLine: Boolean;
        SkipReason: Text;
        ResultText: Text;
        SkipNotes: Text;
    begin
        FromDateFilter := NewFromDate;
        ToDateFilter := NewToDate;
        InterimTemplateCode := EnsureInterimTemplate();

        ContractLine.SetRange("Subscription Contract No.", CustomerContract."No.");
        if SubscriptionHeaderNo <> '' then
            ContractLine.SetRange("Subscription Header No.", SubscriptionHeaderNo)
        else
            ContractLine.SetFilter("Subscription Header No.", '<>%1', '');
        if not ContractLine.FindSet() then
            exit(StrSubstNo(NoUnbilledChangesMsg, CustomerContract."No."));

        repeat
            if not SubLine.Get(ContractLine."Subscription Line Entry No.") then
                SubLine.Init();
            SavedNextBillingDate := SubLine."Next Billing Date";

            // The entry numbers are collected before anything is written. Writing
            // Billing Line Entry No. is what removes a row from this very selection,
            // so modifying it while iterating the filtered set left the link unset -
            // and the "already interim billed" guard keys on that field, so a re-run
            // created duplicate interim lines.
            CollectUnbilledChanges(ContractLine."Subscription Header No.", PendingEntryNos);
            if MarkNettedUnbilledChanges(PendingEntryNos) then
                NettedCount += PendingEntryNos.Count()
            else
                foreach PendingEntryNo in PendingEntryNos do begin
                    if not QtyHistory.Get(PendingEntryNo) then
                        continue;
                    if ChangeIsAheadOfBilling(QtyHistory) then begin
                        MarkBilledByRegularBilling(QtyHistory.EntryNo085SKC);
                        AddNote(SkipNotes, StrSubstNo(AheadOfBillingNoteMsg, QtyHistory.SubscriptionHeaderNo085SKC, QtyHistory.ChangeDate085SKC));
                        continue;
                    end;

                    SkipLine := false;
                    SkipReason := '';
                    OnBeforeCreateInterimBillingLine(QtyHistory, SubLine, SkipLine, SkipReason);
                    if SkipLine then begin
                        AddNote(SkipNotes, SkipReason);
                        SkippedCount += 1;
                        continue;
                    end;

                    if not FindBillingPeriod(SubLine, QtyHistory.ChangeDate085SKC, BillingFrom, BillingTo) then begin
                        AddNote(SkipNotes, StrSubstNo(NoBillingArchiveMsg, QtyHistory.SubscriptionHeaderNo085SKC, QtyHistory.ChangeDate085SKC));
                        SkippedCount += 1;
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
                        AddNote(SkipNotes, StrSubstNo(CannotComputeProRataMsg, QtyHistory.SubscriptionHeaderNo085SKC, QtyHistory.ChangeDate085SKC));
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

            // An interim charge sits inside a period that was already invoiced, so creating
            // its billing line must not move the regular billing schedule.
            RestoreNextBillingDate(ContractLine."Subscription Line Entry No.", SavedNextBillingDate);
        until ContractLine.Next() = 0;

        if (LineCount = 0) and (NettedCount > 0) then
            ResultText := StrSubstNo(NettedUnbilledChangesMsg, NettedCount, CustomerContract."No.")
        else
            if LineCount = 0 then
                ResultText := StrSubstNo(NoUnbilledChangesMsg, CustomerContract."No.")
            else begin
                if NettedCount > 0 then
                    AddNote(SkipNotes, StrSubstNo(NettedUnbilledChangesMsg, NettedCount, CustomerContract."No."));
                if SkippedCount > 0 then
                    ResultText := StrSubstNo(BillingLinesCreatedWithSkipsMsg, LineCount, CustomerContract."No.", SkippedCount)
                else
                    ResultText := StrSubstNo(BillingLinesCreatedMsg, LineCount, CustomerContract."No.");
            end;
        AddNote(ResultText, SkipNotes);
        exit(ResultText);
    end;

    local procedure AddNote(var Notes: Text; Note: Text)
    begin
        if Note = '' then
            exit;
        if Notes <> '' then
            Notes += ' ';
        Notes += Note;
    end;

    /// <summary>
    /// Snapshots the quantity history rows still awaiting interim billing for one
    /// subscription, as primary keys rather than a live filtered cursor. Only rows
    /// that interim billing should bill are collected.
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
        if QtyHistory.FindSet() then
            repeat
                if ChangeIsInterimBillable(QtyHistory) then
                    EntryNos.Add(QtyHistory.EntryNo085SKC);
            until QtyHistory.Next() = 0;
    end;

    /// <summary>
    /// When the unbilled rows of one subscription end at the quantity they started from,
    /// nothing is owed. The rows are stamped so they no longer block regular billing and
    /// no interim line is created for them.
    /// </summary>
    local procedure MarkNettedUnbilledChanges(EntryNos: List of [Integer]): Boolean
    var
        FirstHistory: Record SubQuantityHistory085SKC;
        LastHistory: Record SubQuantityHistory085SKC;
        QtyHistory: Record SubQuantityHistory085SKC;
        EntryNo: Integer;
    begin
        if EntryNos.Count() < 2 then
            exit(false);
        if not FirstHistory.Get(EntryNos.Get(1)) then
            exit(false);
        if not LastHistory.Get(EntryNos.Get(EntryNos.Count())) then
            exit(false);
        if FirstHistory.OldQuantity085SKC <> LastHistory.NewQuantity085SKC then
            exit(false);

        foreach EntryNo in EntryNos do
            if QtyHistory.Get(EntryNo) then begin
                QtyHistory.Reason085SKC := CopyStr(ReversedBeforeBillingTok, 1, MaxStrLen(QtyHistory.Reason085SKC));
                QtyHistory.Modify(false);
            end;
        exit(true);
    end;

    /// <summary>
    /// Only a history row whose direction matches the billed amount was invoiced by that
    /// billing line. An opposite movement linked to the same line stays unbilled so a later
    /// run can bill it.
    /// </summary>
    local procedure QuantityChangeMatchesBillingLineSign(QtyHistory: Record SubQuantityHistory085SKC; BillingLine: Record "Billing Line"): Boolean
    begin
        if (QtyHistory.DeltaQuantity085SKC > 0) and (BillingLine.Amount < 0) then
            exit(false);
        if (QtyHistory.DeltaQuantity085SKC < 0) and (BillingLine.Amount > 0) then
            exit(false);
        exit(true);
    end;

    local procedure RestoreNextBillingDate(EntryNo: Integer; SavedDate: Date)
    var
        SubLine: Record "Subscription Line";
    begin
        if EntryNo = 0 then
            exit;
        if not SubLine.Get(EntryNo) then
            exit;
        if SubLine."Next Billing Date" = SavedDate then
            exit;
        SubLine."Next Billing Date" := SavedDate;
        SubLine.Modify(false);
    end;

    local procedure RestoreNextBillingDates(SavedDates: Dictionary of [Integer, Date])
    var
        EntryNo: Integer;
    begin
        foreach EntryNo in SavedDates.Keys() do
            RestoreNextBillingDate(EntryNo, SavedDates.Get(EntryNo));
    end;

    local procedure SnapshotNextBillingDates(var BillingLine: Record "Billing Line"; var SavedDates: Dictionary of [Integer, Date]; var BillingLineEntryNos: List of [Integer])
    var
        SubLine: Record "Subscription Line";
        EntryNo: Integer;
    begin
        Clear(SavedDates);
        Clear(BillingLineEntryNos);
        if BillingLine.FindSet() then
            repeat
                BillingLineEntryNos.Add(BillingLine."Entry No.");
                EntryNo := BillingLine."Subscription Line Entry No.";
                if not SavedDates.ContainsKey(EntryNo) then
                    if SubLine.Get(EntryNo) then
                        SavedDates.Add(EntryNo, SubLine."Next Billing Date");
            until BillingLine.Next() = 0;
    end;

    /// <summary>
    /// Raised for every quantity history row that passes the built-in interim billing
    /// filters. Set Skip to exclude the row from interim billing entirely, for example rows
    /// written by an import that only aligns the quantity with an external system. Skipped
    /// rows are neither billed nor do they block the regular billing proposal.
    /// </summary>
    /// <param name="QtyHistory">The quantity history row being evaluated.</param>
    /// <param name="Skip">Set to true to exclude the row.</param>
    [IntegrationEvent(false, false)]
    local procedure OnBeforeIncludeQuantityChange(QtyHistory: Record SubQuantityHistory085SKC; var Skip: Boolean)
    begin
    end;

    /// <summary>
    /// Raised before an interim billing line is created for a quantity history row. Set Skip
    /// to leave the row unbilled for this run, and SkipReason to explain why in the result
    /// text. Unlike OnBeforeIncludeQuantityChange, a skipped row stays pending.
    /// </summary>
    /// <param name="QtyHistory">The quantity history row about to be billed.</param>
    /// <param name="SubscriptionLine">The customer subscription line the charge is created for.</param>
    /// <param name="Skip">Set to true to skip the row in this run.</param>
    /// <param name="SkipReason">Text added to the result summary when the row is skipped.</param>
    [IntegrationEvent(false, false)]
    local procedure OnBeforeCreateInterimBillingLine(QtyHistory: Record SubQuantityHistory085SKC; SubscriptionLine: Record "Subscription Line"; var Skip: Boolean; var SkipReason: Text)
    begin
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
        DesiredQty := 0;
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
        BestBillingFrom := 0D;
        BestBillingTo := 0D;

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

    /// <summary>
    /// True when the contract has quantity changes that interim billing still has to bill.
    /// </summary>
    /// <param name="ContractNo">The customer subscription contract number.</param>
    /// <returns>True if at least one billable quantity change is waiting for interim billing.</returns>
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
                        if ChangeIsInterimBillable(QtyHistory) then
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

    /// <summary>
    /// True when interim billing is enabled in Subscription Contract Setup.
    /// </summary>
    /// <returns>True if quantity changes are captured for interim billing.</returns>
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
                if QuantityChangeMatchesBillingLineSign(QtyHistory, BillingLine) then begin
                    QtyHistory.InterimBilled085SKC := true;
                    QtyHistory.InterimBillingDate085SKC := Today();
                    QtyHistory.InterimDocNo085SKC := BillingLineArchive."Document No.";
                    QtyHistory.Modify(false);
                end;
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
                        if ChangeIsInterimBillable(QtyHistory) then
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
}
