type Order = {id:string, status:string, updated_at?:string};
type Request = {phase:string, method:string, args:any[], result:any, state:string};
const input: Request = JSON.parse(__host(""));
function valid(s: string): boolean {
    if (typeof s !== "string" || s.length < 1 || s.length > 64) return false;
    for (var i = 0; i < s.length; i++) {
        var n = s.charCodeAt(i);
        if (n !== 45 && n !== 95 && !(n >= 48 && n <= 57) && !(n >= 65 && n <= 90) && !(n >= 97 && n <= 122)) return false;
    }
    return true;
}
function order(row: any): Order {
    return {id:row.key, status:row.value.status, updated_at:row.revision};
}
function handle(r: Request): any {
    if (r.phase === "result") {
        var data = r.result;
        if (r.state === "create") return {reply:{id:data.key, updated_at:data.revision}};
        if (r.state === "get") return {reply:{order:order(data)}};
        var items: Order[] = [];
        for (var i = 0; i < data.items.length; i++) items.push(order(data.items[i]));
        return {reply:{items:items, total:data.total}};
    }
    var bad = {error:"invalid_arguments"};
    if (r.method !== "create" && r.method !== "get" && r.method !== "list") return {error:"unknown_method"};
    if (r.args.length !== 1) return bad;
    var a = r.args[0];
    if (!a || typeof a !== "object" || Array.isArray(a)) return bad;
    var count = Object.keys(a).length;
    if (r.method === "list") {
        var offset = a.offset === undefined ? 0 : a.offset;
        var limit = a.limit === undefined ? 10 : a.limit;
        if (typeof offset !== "number" || offset < 0 || offset > 1000 || offset % 1 !== 0 ||
            typeof limit !== "number" || limit < 0 || limit > 10 || limit % 1 !== 0) return bad;
        if (a.offset !== undefined) count = count - 1;
        if (a.limit !== undefined) count = count - 1;
        var filter = null;
        if (a.status !== undefined) {
            if (!valid(a.status)) return bad;
            filter = {field:"status", equals:a.status};
            count = count - 1;
        }
        if (count !== 0) return bad;
        return {state:"list",query:{op:"scan",entity:"orders",offset:offset,limit:limit,filter:filter}};
    }
    if (!valid(a.id)) return bad;
    if (r.method === "get") {
        if (count !== 1) return bad;
        return {state:"get",query:{op:"get",entity:"orders",key:a.id}};
    }
    if (count !== 3 || a.status !== "new" || !valid(a.operationId)) return bad;
    return {state:"create",query:{op:"insert",entity:"orders",key:a.id,operationId:a.operationId,value:{status:a.status}}};
}
JSON.stringify(handle(input));
