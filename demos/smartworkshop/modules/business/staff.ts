import { repository } from "../../../../services/repository";
export const service = repository({
	staff_members:
		"createStaff:id:email getStaff:get updateStaff:update deleteStaff:delete listStaff:list getStaffByEmail:get:email",
	staff_shifts:
		"createShift:id getShift:get updateShift:update deleteShift:delete listShifts:list",
	staff_absences: "createAbsence:id deleteAbsence:delete listAbsences:list",
});
