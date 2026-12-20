// Behemoth SQL index: content and object metadata are addressed Mosaic blocks.
declare function __host(input:string):string;
declare function print(output:string):void;
const input = JSON.parse(__host(''));
function send(value:any) { print(JSON.stringify(value)); }
function query(plan:any, rows:any[], limit:number, offset:number, operationId:string) {
  return {entity:'sql', key:'files1', op:plan.kind === 'select' || plan.kind === 'count' ? 'sqlRead' : 'sqlWrite', value:{plan, rows}, limit, offset, operationId};
}
if (input.phase === 'result') send({reply:input.result});
else {
  const method = input.method || '';
  const args = input.args || [];
  const fields = ['id','parent','name','kind','meta','size','mime','created'];
  let plan:any = null, rows:any[] = [], operationId = '', limit = 30, offset = 0;
  if (method === 'migrate') {
    plan = {kind:'create',tables:[{name:'entries',fields,indexes:[{name:'parent_name_idx',fields:['parent','name','id']}]}]};
    operationId = 'files-schema-v1';
  } else if (method === 'create') {
    const row = args[0];
    if (Array.isArray(row) && row.length === fields.length && typeof row[0] === 'string' && row[0].length > 0) {
      plan = {kind:'insert',table:'entries',fields}; rows = [row]; operationId = 'entry:' + row[0];
    }
  } else if (method === 'list' || method === 'count') {
    const parent = String(args[0] || 'root'); limit = Number(args[1] || 30); offset = Number(args[2] || 0);
    if (limit > 0 && limit <= 100 && offset >= 0 && offset <= 1000000) {
      plan = {kind:method === 'list' ? 'select' : 'count',table:'entries',filter:'parent',order:['parent','name','id']}; rows = [[parent]];
    }
  } else if (method === 'get') {
    const id = String(args[0] || ''); if (id) {plan = {kind:'select',table:'entries',filter:'id'}; rows = [[id]];}
  } else if (method === 'delete') {
    const id = String(args[0] || ''); if (id && id !== 'root') {plan = {kind:'delete',table:'entries',filter:'id'}; rows = [[id]];}
  }
  if (plan) send({query:query(plan,rows,limit,offset,operationId)}); else send({error:'invalid_arguments'});
}
