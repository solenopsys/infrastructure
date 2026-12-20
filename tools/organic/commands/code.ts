import {
	createCommandProcessor,
	optionalString,
	ORGANIC_PLUGINS,
	plugin,
	type CommandDefinition,
	type JsonObject,
	type UIModel,
} from "../base";

type CodeResult = { output?: string; error?: string };

function positionalArguments(input: JsonObject): string[] {
	const raw = input._args;
	if (typeof raw !== "string") return [];
	const result: string[] = [];
	for (const part of raw.split(" ")) if (part.length > 0) result.push(part);
	return result;
}

function payload(input: JsonObject): JsonObject {
	const value: JsonObject = { workdir: optionalString(input, "workdir") ?? "." };
	return value;
}

function invoke(input: JsonObject, method: string, extra: JsonObject = {}): CodeResult {
	const request = { ...payload(input), ...extra };
	return plugin(ORGANIC_PLUGINS.code).command<CodeResult>(method, request);
}

function resultModel(result: CodeResult): UIModel {
	if (typeof result.error === "string") return { view: "text", text: `error: ${result.error}` };
	return { view: "text", text: result.output ?? "" };
}

const init: CommandDefinition<CodeResult> = {
	name: "init",
	description: "Initialize a CODE source repository.",
	usage: `o code init [store-url-or-unix-socket]`,
	execute(input: JsonObject): CodeResult {
		const args = positionalArguments(input);
		const target = optionalString(input, "store") ?? optionalString(input, "mosaicUrl") ?? (args.length > 0 ? args[0] : undefined);
		return invoke(input, "init", target ? { store: target } : {});
	},
	formatResult: resultModel,
};

const add: CommandDefinition<CodeResult> = {
	name: "add",
	description: "Stage source files as content-addressed blocks.",
	usage: `o code add <file...>`,
	execute(input: JsonObject): CodeResult {
		const paths = input.paths ?? positionalArguments(input);
		if (!Array.isArray(paths) || paths.length === 0) throw new Error("At least one file is required.");
		return invoke(input, "add", { paths });
	},
	formatResult: resultModel,
};

const remove: CommandDefinition<CodeResult> = {
	name: "rm",
	description: "Stage source file deletions.",
	usage: `o code rm <path...>`,
	execute(input: JsonObject): CodeResult {
		const paths = input.paths ?? positionalArguments(input);
		if (!Array.isArray(paths) || paths.length === 0) throw new Error("At least one path is required.");
		return invoke(input, "remove", { paths });
	},
	formatResult: resultModel,
};

const status: CommandDefinition<CodeResult> = {
	name: "status",
	description: "Show HEAD, tracked changes, and staged files.",
	usage: `o code status`,
	execute(input: JsonObject): CodeResult {
		return invoke(input, "status");
	},
	formatResult: resultModel,
};

const commit: CommandDefinition<CodeResult> = {
	name: "commit",
	description: "Write a source tree and commit block.",
	usage: `o code commit -m <message>`,
	execute(input: JsonObject): CodeResult {
		const args = positionalArguments(input);
		const message = optionalString(input, "message") ?? (args.length > 0 && args[0] === "-m" ? args.slice(1).join(" ") : undefined);
		if (!message) throw new Error("Commit message is required.");
		return invoke(input, "commit", { message });
	},
	formatResult: resultModel,
};

const log: CommandDefinition<CodeResult> = {
	name: "log",
	description: "Walk the commit history.",
	usage: `o code log`,
	execute(input: JsonObject): CodeResult {
		return invoke(input, "log");
	},
	formatResult: resultModel,
};

const verify: CommandDefinition<CodeResult> = {
	name: "verify",
	description: "Verify every block reachable from a commit hash.",
	usage: `o code verify <root-hash>`,
	execute(input: JsonObject): CodeResult {
		const args = positionalArguments(input);
		const hash = optionalString(input, "hash") ?? (args.length > 0 ? args[0] : undefined);
		if (!hash) throw new Error("Root hash is required.");
		return invoke(input, "verify", { hash });
	},
	formatResult: resultModel,
};

const checkout: CommandDefinition<CodeResult> = {
	name: "checkout",
	description: "Restore a source snapshot by commit hash.",
	usage: `o code checkout <root-hash>`,
	execute(input: JsonObject): CodeResult {
		const args = positionalArguments(input);
		const hash = optionalString(input, "hash") ?? (args.length > 0 ? args[0] : undefined);
		if (!hash) throw new Error("Root hash is required.");
		return invoke(input, "checkout", { hash });
	},
	formatResult: resultModel,
};

const pull: CommandDefinition<CodeResult> = {
	name: "pull",
	description: "Restore a source snapshot by commit hash.",
	usage: `o code pull <root-hash>`,
	execute(input: JsonObject): CodeResult {
		const args = positionalArguments(input);
		const hash = optionalString(input, "hash") ?? (args.length > 0 ? args[0] : undefined);
		if (!hash) throw new Error("Root hash is required.");
		return invoke(input, "pull", { hash });
	},
	formatResult: resultModel,
};

const reset: CommandDefinition<CodeResult> = {
	name: "reset",
	description: "Clear staged changes.",
	usage: `o code reset`,
	execute(input: JsonObject): CodeResult {
		return invoke(input, "reset");
	},
	formatResult: resultModel,
};

export default () => createCommandProcessor("code", [init, add, remove, status, commit, log, verify, checkout, pull, reset]);
