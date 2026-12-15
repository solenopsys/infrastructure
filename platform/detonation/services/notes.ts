type Note = {id:string, text:string};
const r = JSON.parse(__host(""));
function handle(): any {
    if (r.phase === "result") {
        if (r.state && r.state.next)
            return {query:{entity:"notes",op:"get",key:r.state.next},state:{first:r.result.value.text}};
        if (r.state && r.state.first !== undefined)
            return {reply:{texts:[r.state.first,r.result.value.text]}};
        return {reply:{text:r.result.value.text}};
    }
    if (r.method === "ping") return {reply:{message:"ready"}};
    const note: Note = r.args[0];
    if (!note || typeof note.id !== "string") return {error:"invalid_arguments"};
    if (r.method === "save" && typeof note.text === "string")
        return {query:{entity:"notes",op:"insert",key:note.id,operationId:note.id,value:{text:note.text}}};
    if (r.method === "pair" && typeof r.args[1] === "string")
        return {query:{entity:"notes",op:"get",key:note.id},state:{next:r.args[1]}};
    if (r.method === "read") return {query:{entity:"notes",op:"get",key:note.id}};
    return {error:"unknown_method"};
}
JSON.stringify(handle());
