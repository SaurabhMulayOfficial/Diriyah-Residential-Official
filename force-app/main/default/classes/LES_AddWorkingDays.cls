// DIR-2233: re-shipped with the Quote validity release so every org gets the full set (PR #1092 never deployed).
/**
 * Adds N working days to a base date using the org's Default Business Hours
 * (working weekdays + holidays). It only calculates a date; it never touches the Lead.
 *
 * Usage from Flow:
 *  - Initial protection : baseDate = today (Start Date), workingDays blank -> uses Custom Label
 *                         LES_Broker_Lead_Initial_Protection_Days. Result is stored in End Date.
 *  - Extension          : baseDate = current End Date, workingDays = LES_Extend_By_Days__c.
 *                         Result is stored in End Date only; Start Date is left unchanged.
 */
public with sharing class LES_AddWorkingDays {
    private static final Integer FALLBACK_DAYS = 30;

    public class LES_AddWorkingDaysException extends Exception {}

    public class Req {
        @InvocableVariable(required=true label='Base Date (Today for initial, current End Date for extension)')
        public Date baseDate;
        @InvocableVariable(required=false label='Working Days (blank = initial protection label)')
        public Integer workingDays;
    }

    @InvocableMethod(label='Add Working Days' description='Returns baseDate + N working days per Default Business Hours')
    public static List<Date> add(List<Req> reqs) {
        List<BusinessHours> businessHoursLst = new RES_BusinessHoursDAOLayer().getDefaultBusinessHours();
        if (businessHoursLst == null || businessHoursLst.isEmpty()) {
            throw new LES_AddWorkingDaysException('No default Business Hours found. Configure Default Business Hours in Setup.');
        }
        BusinessHours bh = businessHoursLst[0];
        Integer defaultDays = getInitialProtectionDays();
        List<Date> out = new List<Date>();
        for (Req r : reqs) {
            Integer days = r.workingDays != null ? r.workingDays : defaultDays;
            Date cursor = r.baseDate;
            Integer n = 0;
            while (n < days) {
                // GMT midnight keeps the calendar date stable regardless of running user's time zone
                Datetime next = BusinessHours.nextStartDate(
                    bh.Id, Datetime.newInstanceGmt(cursor.addDays(1), Time.newInstance(0, 0, 0, 0)));
                cursor = next.dateGmt();
                n++;
            }
            out.add(cursor);
        }
        return out;
    }

    public static Integer getInitialProtectionDays() {
        try {
            Integer v = Integer.valueOf(System.Label.LES_Broker_Lead_Initial_Protection_Days.trim());
            return v > 0 ? v : FALLBACK_DAYS;
        } catch (Exception e) {
            return FALLBACK_DAYS;
        }
    }
}