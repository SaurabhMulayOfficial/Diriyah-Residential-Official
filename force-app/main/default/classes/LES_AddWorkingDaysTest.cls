@IsTest
private class LES_AddWorkingDaysTest {
    private static Boolean isWorkingDay(Id bhId, Date d) {
        // 09:00 GMT = 12:00 Riyadh, inside the 9-5 working window
        return BusinessHours.isWithin(bhId, Datetime.newInstanceGmt(d, Time.newInstance(9, 0, 0, 0)));
    }

    private static Id getDefaultBusinessHoursId() {
        return new RES_BusinessHoursDAOLayer().getDefaultBusinessHours()[0].Id;
    }

    @IsTest
    static void addsWorkingDaysSkippingNonWorkingDays() {
        Id bhId = getDefaultBusinessHoursId();
        Date start = Date.today();

        LES_AddWorkingDays.Req r = new LES_AddWorkingDays.Req();
        r.baseDate = start;
        r.workingDays = 5;

        Test.startTest();
        List<Date> res = LES_AddWorkingDays.add(new List<LES_AddWorkingDays.Req>{ r });
        Test.stopTest();

        System.assertEquals(1, res.size());
        System.assert(res[0] > start.addDays(4), 'Result must be at least 5 calendar days out');
        System.assert(isWorkingDay(bhId, res[0]), 'Result must fall on a working day');
        // Count working days between start (exclusive) and result (inclusive) == 5
        Integer cnt = 0;
        for (Date d = start.addDays(1); d <= res[0]; d = d.addDays(1)) {
            if (isWorkingDay(bhId, d)) cnt++;
        }
        System.assertEquals(5, cnt);
    }

    @IsTest
    static void usesCustomLabelWhenDaysBlank() {
        LES_AddWorkingDays.Req r = new LES_AddWorkingDays.Req();
        r.baseDate = Date.today();

        Test.startTest();
        List<Date> res = LES_AddWorkingDays.add(new List<LES_AddWorkingDays.Req>{ r });
        Test.stopTest();

        Integer expected = LES_AddWorkingDays.getInitialProtectionDays();
        Id bhId = getDefaultBusinessHoursId();
        Integer cnt = 0;
        for (Date d = r.baseDate.addDays(1); d <= res[0]; d = d.addDays(1)) {
            if (isWorkingDay(bhId, d)) cnt++;
        }
        System.assertEquals(expected, cnt);
    }
}