import { repository } from "../../../../services/repository";
export const service = repository({
	community_sections:
		"saveSection:id readSection:get deleteSection:delete listSections:list",
	community_topics:
		"createTopic:create saveTopic:id readTopic:get deleteTopic:delete listTopics:list inspectTopics:count",
});
