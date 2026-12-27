// Code's SQL index stores pointers and commit metadata; source bytes live in Mosaic.
declare function __host(input: string): string;
declare function print(output: string): void;
const input = JSON.parse(__host(""));
function reply(value: any) { print(JSON.stringify(value)); }
function query(plan: any, rows: any[], limit: number, offset: number, operationId: string) {
  return {entity:"sql", key:"code1", op:plan.kind === "select" || plan.kind === "count" ? "sqlRead" : "sqlWrite", value:{plan:plan, rows:rows}, limit:limit, offset:offset, operationId:operationId};
}
if (input.phase === "result") {
  reply({reply:input.result});
} else {
  const method = input.method || "";
  const args = input.args || [];
  const fields = ["id", "repository", "parent", "tree", "author", "message", "time_ns"];
  let plan: any = null;
  let rows: any[] = [];
  let limit = 30;
  let offset = 0;
  let operationId = "";
  if (method === "migrate") {
    plan = {kind:"create", tables:[{name:"commits", fields:fields, indexes:[{name:"repository_idx", fields:["repository", "time_ns", "id"]}]}]};
    operationId = "code-schema-1";
  } else if (method === "addCommit") {
    const row = args[0];
    if (row && row.length === 7) { plan = {kind:"insert", table:"commits", fields:fields}; rows = [row]; operationId = "commit:" + row[0]; }
  } else if (method === "commits" || method === "count") {
    const repo = String(args[0] || "");
    limit = Number(args[1] || 30); offset = Number(args[2] || 0);
    if (repo && limit > 0 && limit <= 100 && offset >= 0 && offset <= 1000000) {
      plan = {kind:method === "count" ? "count" : "select", table:"commits", filter:"repository", order:["repository", "time_ns", "id"]}; rows = [[repo]];
    }
  } else if (method === "get") {
    const id = String(args[0] || "");
    if (id) { plan = {kind:"select", table:"commits", filter:"id"}; rows = [[id]]; }
  }
  if (plan) reply({query:query(plan, rows, limit, offset, operationId)});
  else reply({error:"invalid_arguments"});
}
