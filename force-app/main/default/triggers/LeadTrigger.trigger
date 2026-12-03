/*
    * Use Utility/Service classes to implement the logic. And call those methods from Trigger Handler.
    * RES_LeadMiddleware segregates leads by record type and checks the Residential / Commercial config flags.
*/

trigger LeadTrigger on Lead (after insert, after update, after delete, after undelete, before insert, before update, before delete) {
    RES_LeadMiddleware.run();
}
