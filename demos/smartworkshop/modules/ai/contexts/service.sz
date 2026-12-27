import { repository } from "../../../../../services/repository";
import { ordered } from "../../../../../services/orm";

const DEFAULT_LANGUAGE = "en";
const NAME_SHAPE = /^[A-Za-z0-9_.-]{1,128}$/;
const LANGUAGE_SHAPE = /^[a-z]{2,8}(-[a-z0-9]{2,8})?$/;

function name(value: unknown): string {
	if (typeof value !== "string") throw "invalid_arguments";
	const result = value.trim();
	if (!NAME_SHAPE.test(result) || result.includes(".."))
		throw "invalid_arguments";
	return result;
}

function language(value?: unknown): string {
	if (value == null) return DEFAULT_LANGUAGE;
	if (typeof value !== "string") throw "invalid_arguments";
	const result = value.trim().toLowerCase();
	if (!result) return DEFAULT_LANGUAGE;
	if (!LANGUAGE_SHAPE.test(result)) throw "invalid_arguments";
	return result;
}

function context(row: any) {
	return {
		name: row.name,
		language: row.language,
		data: row.data == null ? null : row.data,
		updatedAt: row.updatedAt,
	};
}

function summary(row: any) {
	return {
		name: row.name,
		language: row.language,
		updatedAt: row.updatedAt,
		size: JSON.stringify({
			name: row.name,
			language: row.language,
			data: row.data,
			updatedAt: row.updatedAt,
		}).length,
	};
}

export const service = repository(
	{ contexts: "" },
	(tx, method, args) => {
		const table = "contexts";
		if (method === "saveContext") {
			const input = args[0];
			if (!input || typeof input !== "object" || Array.isArray(input))
				throw "invalid_arguments";
			const contextName = name(input.name);
			const contextLanguage = language(input.language);
			const id = contextLanguage + "/" + contextName;
			const row = {
				id,
				name: contextName,
				language: contextLanguage,
				data: input.data,
				updatedAt: tx.epochMs,
			};
			const current = tx.find(table, id);
			if (current) {
				tx.patch(table, id, row);
				current.updatedAt = tx.epochMs;
				return summary(current);
			}
			return summary(tx.insert(table, row));
		}
		if (method === "getContext") {
			const contextName = name(args[0]);
			const contextLanguage = language(args[1]);
			const row =
				tx.find(table, contextLanguage + "/" + contextName) ||
				(contextLanguage !== DEFAULT_LANGUAGE
					? tx.find(table, DEFAULT_LANGUAGE + "/" + contextName)
					: null) ||
				tx.rows(table).find((row) => row.name === contextName) ||
				null;
			return row ? context(row) : null;
		}
		if (method === "listContexts") {
			const params = args[0] || {};
			if (typeof params !== "object" || Array.isArray(params))
				throw "invalid_arguments";
			const offset = params.offset == null ? 0 : params.offset;
			const limit = params.limit == null ? 100 : params.limit;
			if (
				typeof offset !== "number" ||
				typeof limit !== "number" ||
				offset < 0 || offset > 1000000 || offset % 1 ||
				limit < 0 || limit > 100 || limit % 1
			)
				throw "invalid_arguments";
			const requestedLanguage = params.language == null || params.language === ""
				? null
				: language(params.language);
			const filter = params.filter || {};
			if (typeof filter !== "object" || Array.isArray(filter))
				throw "invalid_arguments";
			let rows = tx.rows(table);
			if (requestedLanguage)
				rows = rows.filter((row) => row.language === requestedLanguage);
			const clause = filter.language;
			if (typeof clause === "string")
				rows = rows.filter((row) => row.language === clause);
			else if (clause && typeof clause === "object") {
				if (typeof clause.eq === "string")
					rows = rows.filter((row) => row.language === clause.eq);
				else if (typeof clause.contains === "string")
					rows = rows.filter((row) => row.language.includes(clause.contains));
				else if (Array.isArray(clause.in))
					rows = rows.filter((row) => clause.in.includes(row.language));
			}
			rows = ordered(rows, "updatedAt", true);
			return {
				items: rows.slice(offset, offset + limit).map(summary),
				totalCount: rows.length,
			};
		}
		if (method === "deleteContext") {
			const contextName = name(args[0]);
			const rawLanguage = args[1];
			if (rawLanguage != null && rawLanguage !== "") {
				const id = language(rawLanguage) + "/" + contextName;
				return tx.remove(table, id);
			}
			let deleted = false;
			for (const row of tx.rows(table).slice())
				if (row.name === contextName)
					deleted = tx.remove(table, row.id) || deleted;
			return deleted;
		}
		throw "unknown_method";
	},
);

service.layout = "kv";
