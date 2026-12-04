namespace SKC.Subscription.Test;

using SKC.Subscription;

/// <summary>
/// Manually bound subscriber that excludes quantity history rows with the reason
/// TEST-ALIGN-IMPORT from interim billing, as an import that only aligns quantities would.
/// </summary>
codeunit 50103 InterimSkipSubscrTst085SKC
{
    EventSubscriberInstance = Manual;

    var
        SkippedReasonTok: Label 'TEST-ALIGN-IMPORT', Locked = true;

    [EventSubscriber(ObjectType::Codeunit, Codeunit::InterimBillingMgmt085SKC, 'OnBeforeIncludeQuantityChange', '', false, false)]
    local procedure SkipAlignmentImport(QtyHistory: Record SubQuantityHistory085SKC; var Skip: Boolean)
    begin
        if QtyHistory.Reason085SKC = SkippedReasonTok then
            Skip := true;
    end;
}
