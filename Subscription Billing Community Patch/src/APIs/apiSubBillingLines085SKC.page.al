namespace SKC.Subscription;

using Microsoft.SubscriptionBilling;

page 70631076 apiSubBillingLines085SKC
{
    PageType = API;
    APIPublisher = 'skconsulting';
    APIGroup = 'subscriptionBilling';
    APIVersion = 'v1.0';
    EntityName = 'subscriptionBillingLine';
    EntitySetName = 'subscriptionBillingLines';
    SourceTable = "Billing Line";
    SourceTableView = where(Partner = const(Customer));
    ODataKeyFields = SystemId;
    DelayedInsert = true;
    InsertAllowed = false;
    ModifyAllowed = false;
    DeleteAllowed = false;
    Editable = false;
    Caption = 'Subscription Billing Lines';

    layout
    {
        area(Content)
        {
            repeater(Records)
            {
                field(id; Rec.SystemId) { }
                field(subscriptionContractNo; Rec."Subscription Contract No.") { }
                field(subscriptionHeaderNo; Rec."Subscription Header No.") { }
                field(subscriptionLineEntryNo; Rec."Subscription Line Entry No.") { }
                field(subscriptionDescription; Rec."Subscription Description") { }
                field(billingFrom; Rec."Billing from") { }
                field(billingTo; Rec."Billing to") { }
                field(serviceObjectQuantity; Rec."Service Object Quantity") { }
                field(unitPrice; Rec."Unit Price") { }
                field(amount; Rec.Amount) { }
                field(documentType; Rec."Document Type") { }
                field(documentNo; Rec."Document No.") { }
                field(documentLineNo; Rec."Document Line No.") { }
                field(interimBilling; Rec.InterimBilling085SKC) { }
                field(updateRequired; Rec."Update Required") { }
                field(partner; Rec.Partner) { }
                field(currencyCode; Rec."Currency Code") { }
                field(deferralMethod; Rec.DeferralMethod085SKC) { }
                field(dynamicDeferralTemplate; Rec.DynDeferralTemplate085SKC) { }
            }
        }
    }
}
