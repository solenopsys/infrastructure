/** Organic VM's synchronous capability bridge, shared by command bundles. */
declare function __host(request: string): string;

export type JsonObject = Record<string, unknown>;

/** Dynamically loaded Organic plugins, implemented as .so libraries. */
export const ORGANIC_PLUGINS = {
	execute: "execute",
	http: "http",
	scb: "scb",
	code: "code",
	transplit: "transplit",
} as const;

/** zRun host calls that dispatch to native Zig functions. */
export const ZRUN_PLUGINS = {
	bytecode: "bytecode",
	nrpc: "nrpc",
} as const;

/** Capabilities implemented directly by the Organic CLI. */
export const CLI_PLUGINS = {
	cliUi: "cli-ui",
} as const;

export type PluginName =
	| (typeof ORGANIC_PLUGINS)[keyof typeof ORGANIC_PLUGINS]
	| (typeof ZRUN_PLUGINS)[keyof typeof ZRUN_PLUGINS]
	| (typeof CLI_PLUGINS)[keyof typeof CLI_PLUGINS];

export type UIModel =
	| { view: "text"; text: string }
	| { view: "json"; value: unknown }
	| { view: "summary"; title?: string; fields: Array<{ label: string; value: unknown }> }
	| { view: "list"; title?: string; items: Array<string | { label: string; detail?: string }> }
	| { view: "progress"; title?: string; current: number; total: number; detail?: string }
	| { view: "table"; title?: string; columns: unknown[]; rows: unknown[][] };

export interface PluginHandle {
	command<TResult = unknown>(method: string, payload?: unknown): TResult;
}

export function plugin(name: PluginName): PluginHandle {
	return {
		command<TResult = unknown>(method: string, payload?: unknown): TResult {
			const response = __host(
				JSON.stringify({ op: "plugin.call", plugin: name, method, payload }),
			);
			return JSON.parse(response) as TResult;
		},
	};
}

export function hostContext(): JsonObject {
	const value: unknown = JSON.parse(__host(""));
	if (!value || typeof value !== "object" || Array.isArray(value)) {
		throw new Error("Organic host context must be a JSON object");
	}
	return value as JsonObject;
}

/** Send a JSON view model to Organic CLI's built-in terminal renderer. */
export function display(model: UIModel): void {
	plugin(CLI_PLUGINS.cliUi).command("render", { model });
}

export function requiredString(input: JsonObject, key: string): string {
	const value = input[key];
	if (typeof value !== "string" || value.trim().length === 0) {
		throw new Error(`Missing or invalid '${key}'`);
	}
	return value;
}

export function optionalString(input: JsonObject, key: string): string | undefined {
	const value = input[key];
	if (value === undefined) return undefined;
	if (typeof value !== "string" || value.trim().length === 0) {
		throw new Error(`Invalid '${key}'`);
	}
	return value;
}

export function parseJsonObject(param?: string): JsonObject {
	if (typeof param !== "string" || param.trim().length === 0) return {};
	const raw = param.trim();
	if (raw[0] !== "{") return { _args: raw };
	let value: unknown;
	try {
		value = JSON.parse(raw);
	} catch (error) {
		throw new Error(`Invalid JSON argument: ${String(error)}`);
	}
	if (!value || typeof value !== "object" || Array.isArray(value)) {
		throw new Error("Command argument must be a JSON object");
	}
	return value as JsonObject;
}

export interface CommandDefinition<TResult = unknown> {
	name: string;
	description: string;
	usage: string;
	execute(input: JsonObject): TResult;
	formatResult?(result: TResult): UIModel;
}

const HELP_COMMANDS = new Set(["help", "--help", "-h", ""]);
const HELP_FLAGS = new Set(["--help", "-h", "help"]);

function printSectionHelp(section: string, commands: CommandDefinition[], error?: string): void {
	const commandLines = commands
		.map((entry) => `  ${section} ${entry.name}\t${entry.description}`)
		.join("\n");
	let output = `${section} commands\n`;
	if (error) output += `\n${error}\n`;
	output += `\nUsage: o ${section} <command> [JSON arguments]\n\nCommands:\n${commandLines}\n\nUse 'o ${section} <command> --help' for command details.`;
	display({ view: "text", text: output });
}

function printCommandHelp(section: string, entry: CommandDefinition, error?: string): void {
	let output = `${section} ${entry.name} - ${entry.description}\n`;
	if (error) output += `\n${error}\n`;
	output += `\nUsage: ${entry.usage}`;
	display({ view: "text", text: output });
}

/** Command dispatcher for one Organic section. */
export function createCommandProcessor(
	section: string,
	commands: CommandDefinition[],
): { processCommand(command: string, param?: string): void } {
	return {
		processCommand: (command, param) => dispatchCommand(section, commands, command, param),
	};
}

function dispatchCommand(
	section: string,
	commands: CommandDefinition[],
	command: string,
	param?: string,
): void {
	const argument = typeof param === "string" ? param.trim() : "";
	if (HELP_COMMANDS.has(command)) {
		const entry = commands.find((candidate) => candidate.name === argument);
		if (entry) return printCommandHelp(section, entry);
		return printSectionHelp(section, commands, argument ? `Unknown command '${argument}'.` : undefined);
	}

	const entry = commands.find((candidate) => candidate.name === command);
	if (!entry) return printSectionHelp(section, commands, `Unknown command '${command}'.`);
	if (HELP_FLAGS.has(argument)) return printCommandHelp(section, entry);
	let input: JsonObject;
	try {
		input = parseJsonObject(argument);
	} catch (error) {
		return printCommandHelp(section, entry, errorMessage(error));
	}

	let result: unknown;
	try {
		result = entry.execute(input);
	} catch (error) {
		return printCommandHelp(section, entry, errorMessage(error));
	}

	const model = entry.formatResult
		? entry.formatResult(result)
		: { view: "json", value: result };
	if (model === undefined) throw new Error("Command returned no JSON result");
	display(model);
}

function errorMessage(error: unknown): string {
	return error instanceof Error ? error.message : String(error);
}
