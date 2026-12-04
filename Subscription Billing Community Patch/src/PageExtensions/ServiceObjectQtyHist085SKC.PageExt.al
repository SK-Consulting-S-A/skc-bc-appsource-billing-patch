namespace SKC.Subscription;

using Microsoft.SubscriptionBilling;

pageextension 70631092 ServiceObjectQtyHist085SKC extends "Service Object"
{
    layout
    {
        modify(Quantity)
        {
            trigger OnAssistEdit()
            var
                QtyHistory: Record SubQuantityHistory085SKC;
                QtyHistoryPage: Page SubQuantityHistoryList085SKC;
            begin
                QtyHistory.SetRange(SubscriptionHeaderNo085SKC, Rec."No.");
                QtyHistoryPage.SetTableView(QtyHistory);
                QtyHistoryPage.RunModal();
            end;
        }

        addafter(Description)
        {
            field(SubscriptionStatus085SKC; SubscriptionStatusText)
            {
                ApplicationArea = All;
                Caption = 'Subscription Status';
                Editable = false;
                StyleExpr = SubscriptionStatusStyle;
                ToolTip = 'Specifies the overall status of the customer subscription lines: Active, Partially Closed, or Closed.';
            }
        }

        addfirst(FactBoxes)
        {
            part(SubMargin085SKC; SubMarginFactBox085SKC)
            {
                ApplicationArea = All;
                Caption = 'Subscription Margin';
                SubPageLink = "No." = field("No.");
            }
            part(QuantityHistory085SKC; SubQuantityHistoryList085SKC)
            {
                ApplicationArea = All;
                Caption = 'Quantity History';
                SubPageLink = SubscriptionHeaderNo085SKC = field("No.");
            }
        }
    }

    trigger OnAfterGetRecord()
    begin
        CalcSubscriptionStatus();
    end;

    var
        ActiveLbl: Label 'Active';
        ClosedLbl: Label 'Closed';
        NoLinesLbl: Label 'No Lines';
        PartiallyClosedLbl: Label 'Partially Closed';
        SubscriptionStatusStyle: Text;
        SubscriptionStatusText: Text;

    local procedure CalcSubscriptionStatus()
    var
        ClosedLines: Integer;
        TotalLines: Integer;
    begin
        Rec.CalcFields(CustLineCount085SKC, ClosedCustLineCount085SKC);
        TotalLines := Rec.CustLineCount085SKC;
        ClosedLines := Rec.ClosedCustLineCount085SKC;

        if TotalLines = 0 then begin
            SubscriptionStatusText := NoLinesLbl;
            SubscriptionStatusStyle := 'Standard';
        end else
            if ClosedLines = TotalLines then begin
                SubscriptionStatusText := ClosedLbl;
                SubscriptionStatusStyle := 'Unfavorable';
            end else
                if ClosedLines > 0 then begin
                    SubscriptionStatusText := PartiallyClosedLbl;
                    SubscriptionStatusStyle := 'Ambiguous';
                end else begin
                    SubscriptionStatusText := ActiveLbl;
                    SubscriptionStatusStyle := 'Favorable';
                end;
    end;
}
