import {
	createCommandProcessor,
	optionalString,
	ORGANIC_PLUGINS,
	plugin,
	type CommandDefinition,
	type JsonObject,
	type UIModel,
} from "../base";

type ExecResult = { stdout?: string; stderr?: string; exitCode?: number; error?: string };

function run(command: string, args: string[], cwd: string): ExecResult {
	return plugin(ORGANIC_PLUGINS.execute).command<ExecResult>("run", { command, args, cwd });
}

function resultModel(result: ExecResult): UIModel {
	const text = [result.stdout, result.stderr, result.error].filter(Boolean).join("\n");
	return { view: "text", text: result.exitCode === undefined ? text : text + "\nexit code: " + result.exitCode };
}

const build: CommandDefinition<ExecResult> = {
	name: "build",
	description: "Build the bootable Revolution disk image for QEMU/KVM.",
	usage: "o revolution-image build [JSON arguments]",
	execute(input: JsonObject): ExecResult {
		const root = optionalString(input, "root") ?? ".";
		return run("zig", ["build", "boot-disk"], `${root}/platform/revolution`);
	},
	formatResult: resultModel,
};

const verify: CommandDefinition<ExecResult> = {
	name: "verify",
	description: "Build the Revolution disk image and cold boot it twice in QEMU.",
	usage: "o revolution-image verify [JSON arguments]",
	execute(input: JsonObject): ExecResult {
		const root = optionalString(input, "root") ?? ".";
		return run("zig", ["build", "qemu-boot-disk-test"], `${root}/platform/revolution`);
	},
	formatResult: resultModel,
};

const http: CommandDefinition<ExecResult> = {
	name: "http",
	description: "Boot Revolution in QEMU and fetch a page from its HTTP server.",
	usage: "o revolution-image http [JSON arguments]",
	execute(input: JsonObject): ExecResult {
		const root = optionalString(input, "root") ?? ".";
		return run("zig", ["build", "qemu-http-test"], `${root}/platform/revolution`);
	},
	formatResult: resultModel,
};

const serve: CommandDefinition<ExecResult> = {
	name: "serve",
	description: "Run Revolution's HTTP server in QEMU with localhost port 18080 forwarded to guest port 80.",
	usage: "o revolution-image serve [JSON arguments]",
	execute(input: JsonObject): ExecResult {
		const root = optionalString(input, "root") ?? ".";
		return run("zig", ["build", "qemu-http"], `${root}/platform/revolution`);
	},
	formatResult: resultModel,
};

export default function createSection() {
	return createCommandProcessor("revolution-image", [build, verify, http, serve]);
}
