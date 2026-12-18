import { repository } from "../../../../services/repository";
export const service = repository({
	reviews:
		"createReview:id getReview:get listReviews:list patchReview:update setStatus:set:status replyToReview:set:reply deleteReview:delete inspectReviews:count",
	review_invites:
		"createInvite:create:token listInvites:list patchInvite:update getInviteByToken:get:token",
	review_settings: "",
});
