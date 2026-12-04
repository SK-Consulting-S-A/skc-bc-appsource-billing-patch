namespace SKC.Subscription;

using Microsoft.SubscriptionBilling;

pageextension 70631090 CustContractLineSubp085SKC extends "Customer Contract Line Subp."
{
    layout
    {
        addafter("Service Amount")
        {
            field(NextInvoiceAmount085SKC; NextInvoiceAmount)
            {
                ApplicationArea = All;
                Caption = 'Next Invoice Amount';
                ToolTip = 'Projected amount for the next regular invoice, based on Billing Base Period, Billing Rhythm, and the current line amount.';
                Editable = false;
                BlankZero = true;
                DecimalPlaces = 2 : 2;
            }
            field(SubscriptionClosed085SKC; SubscriptionClosed)
            {
                ApplicationArea = All;
                Caption = 'Subscription Closed';
                ToolTip = 'Indicates whether the linked Subscription Line is closed.';
                Editable = false;
            }
            field(VendorCost085SKC; VendorCostLCY)
            {
                ApplicationArea = All;
                Caption = 'Vendor Cost';
                ToolTip = 'Specifies the Unit Cost (LCY) of the subscription line, used for the margin calculation.';
                Editable = false;
                BlankZero = true;
                DecimalPlaces = 2 : 2;
            }
            field(MarginPct085SKC; MarginPct)
            {
                ApplicationArea = All;
                Caption = 'Margin %';
                ToolTip = 'Specifies the gross margin: (Price after discount - Unit Cost (LCY)) / Price after discount. Red if negative, amber if below 6%.';
                Editable = false;
                BlankZero = true;
                DecimalPlaces = 1 : 1;
                StyleExpr = MarginStyle;
            }
            field(BillingLineCount085SKC; BillingLineCount)
            {
                ApplicationArea = All;
                Caption = 'Billing Lines';
                ToolTip = 'Specifies the number of open billing lines for this subscription line. Click to view.';
                Editable = false;
                BlankZero = true;

                trigger OnDrillDown()
                var
                    BillingLine: Record "Billing Line";
                begin
                    if SubLineEntryNo = 0 then
                        exit;
                    BillingLine.SetRange("Subscription Line Entry No.", SubLineEntryNo);
                    Page.Run(Page::"Billing Lines", BillingLine);
                end;
            }
            field(ArchiveLineCount085SKC; ArchiveLineCount)
            {
                ApplicationArea = All;
                Caption = 'Archive Lines';
                ToolTip = 'Specifies the number of archived billing lines (posted invoices and credit memos) for this subscription line. Click to view.';
                Editable = false;
                BlankZero = true;

                trigger OnDrillDown()
                var
                    BillingLineArchive: Record "Billing Line Archive";
                begin
                    if SubLineEntryNo = 0 then
                        exit;
                    BillingLineArchive.SetRange("Subscription Line Entry No.", SubLineEntryNo);
                    Page.Run(Page::"Archived Billing Lines", BillingLineArchive);
                end;
            }
        }
    }

    actions
    {
        addlast(processing)
        {
            action(OpenSubscriptionCard085SKC)
            {
                ApplicationArea = All;
                Caption = 'Open Subscription';
                Image = ServiceItem;
                ToolTip = 'Open the subscription card for the selected contract line.';

                trigger OnAction()
                var
                    SubscriptionHeader: Record "Subscription Header";
                begin
                    if Rec."Subscription Header No." = '' then
                        exit;
                    SubscriptionHeader.Get(Rec."Subscription Header No.");
                    Page.Run(Page::"Service Object", SubscriptionHeader);
                end;
            }
        }
    }

    trigger OnAfterGetRecord()
    begin
        CalcNextInvoiceAmount();
    end;

    local procedure CalcNextInvoiceAmount()
    var
        SubscriptionLine: Record "Subscription Line";
        PreviewCalc: Codeunit SubInvoicePreviewCalc085SKC;
    begin
        NextInvoiceAmount := 0;
        SubscriptionClosed := false;
        SubLineEntryNo := 0;
        VendorCostLCY := 0;
        MarginPct := 0;
        MarginStyle := '';
        BillingLineCount := 0;
        ArchiveLineCount := 0;
        if not Rec.GetServiceCommitment(SubscriptionLine) then
            exit;
        SubLineEntryNo := SubscriptionLine."Entry No.";
        SubscriptionClosed := SubscriptionLine.Closed;
        SubscriptionLine.CalcFields(Quantity, BillingLineCount085SKC, ArchiveLineCount085SKC);
        NextInvoiceAmount := PreviewCalc.CalcNextInvoiceAmount(
            SubscriptionLine."Billing Base Period",
            SubscriptionLine."Billing Rhythm",
            SubscriptionLine.Amount);
        BillingLineCount := SubscriptionLine.BillingLineCount085SKC;
        ArchiveLineCount := SubscriptionLine.ArchiveLineCount085SKC;
        CalcMargin(SubscriptionLine);
    end;

    local procedure CalcMargin(SubscriptionLine: Record "Subscription Line")
    var
        EffectivePrice: Decimal;
    begin
        VendorCostLCY := SubscriptionLine."Unit Cost (LCY)";
        EffectivePrice := SubscriptionLine.Price * (1 - SubscriptionLine."Discount %" / 100);

        if EffectivePrice <> 0 then
            MarginPct := Round((EffectivePrice - VendorCostLCY) / EffectivePrice * 100, 0.1)
        else
            if VendorCostLCY <> 0 then
                MarginPct := -100;

        if MarginPct < 0 then
            MarginStyle := 'Unfavorable'
        else
            if MarginPct < 6 then
                MarginStyle := 'Ambiguous'
            else
                MarginStyle := 'Favorable';
    end;

    var
        NextInvoiceAmount: Decimal;
        VendorCostLCY: Decimal;
        MarginPct: Decimal;
        BillingLineCount: Integer;
        ArchiveLineCount: Integer;
        SubLineEntryNo: Integer;
        MarginStyle: Text;
        SubscriptionClosed: Boolean;
}
