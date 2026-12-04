namespace SKC.Subscription;

using Microsoft.SubscriptionBilling;

page 70631079 apiVendBillLineArch085SKC
{
    PageType = API;
    APIPublisher = 'skconsulting';
    APIGroup = 'subscriptionBilling';
    APIVersion = 'v1.0';
    EntityName = 'vendorBillingLineArchive';
    EntitySetName = 'vendorBillingLineArchives';
    SourceTable = "Billing Line Archive";
    SourceTableView = where(Partner = const(Vendor));
    ODataKeyFields = SystemId;
    DelayedInsert = true;
    InsertAllowed = true;
    ModifyAllowed = true;
    DeleteAllowed = false;
    Caption = 'Vendor Billing Line Archives';

    layout
    {
        area(Content)
        {
            repeater(Records)
            {
                field(id; Rec.SystemId) { }
                field(entryNo; Rec."Entry No.")
                {
                    Editable = false;
                }
                field(subscriptionContractNo; Rec."Subscription Contract No.") { }
                field(subscriptionContractLineNo; Rec."Subscription Contract Line No.") { }
                field(subscriptionHeaderNo; Rec."Subscription Header No.") { }
                field(subscriptionLineEntryNo; Rec."Subscription Line Entry No.") { }
                field(subscriptionDescription; Rec."Subscription Description") { }
                field(billingFrom; Rec."Billing from") { }
                field(billingTo; Rec."Billing to") { }
                field(serviceObjectQuantity; Rec."Service Object Quantity") { }
                field(unitPrice; Rec."Unit Price") { }
                field(unitCostLCY; Rec."Unit Cost (LCY)") { }
                field(discountPercent; Rec."Discount %") { }
                field(amount; Rec.Amount) { }
                field(documentType; Rec."Document Type") { }
                field(documentNo; Rec."Document No.") { }
                field(documentLineNo; Rec."Document Line No.") { }
                field(partner; Rec.Partner) { }
                field(partnerNo; Rec."Partner No.") { }
                field(currencyCode; Rec."Currency Code") { }
                field(billingRhythm; Rec."Billing Rhythm") { }
                field(subscriptionLineDescription; Rec."Subscription Line Description") { }
            }
        }
    }
}
