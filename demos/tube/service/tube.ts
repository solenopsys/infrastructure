// The feed is an indexed Behemoth table; media, thumbnail and metadata are Mosaic blocks.
declare function __host(input:string):string;
declare function print(output:string):void;
const input=JSON.parse(__host(''));
function send(value:any){print(JSON.stringify(value));}
function query(plan:any,rows:any[],limit:number,offset:number,operationId:string){
  return {entity:'sql',key:'tube1',op:plan.kind==='select'||plan.kind==='count'?'sqlRead':'sqlWrite',value:{plan,rows},limit,offset,operationId};
}
if(input.phase==='result')send({reply:input.result});
else{
  const method=input.method||'',args=input.args||[];
  const fields=['id','title','kind','mime','size','meta','thumbnail','created'];
  let plan:any=null,rows:any[]=[],operationId='',limit=30,offset=0;
  if(method==='migrate'){
    plan={kind:'create',tables:[{name:'posts',fields,indexes:[{name:'created_idx',fields:['created','id']}]}]};operationId='tube-schema-v1';
  }else if(method==='create'){
    const row=args[0];if(Array.isArray(row)&&row.length===fields.length&&typeof row[0]==='string'&&row[0].length>0){plan={kind:'insert',table:'posts',fields};rows=[row];operationId='post:'+row[0];}
  }else if(method==='list'||method==='count'){
    limit=Number(args[0]||30);offset=Number(args[1]||0);
    if(limit>0&&limit<=100&&offset>=0&&offset<=1000000)plan={kind:method==='list'?'select':'count',table:'posts',order:['created','id']};
  }else if(method==='get'){
    const id=String(args[0]||'');if(id){plan={kind:'select',table:'posts',filter:'id'};rows=[[id]];}
  }else if(method==='delete'){
    const id=String(args[0]||'');if(id){plan={kind:'delete',table:'posts',filter:'id'};rows=[[id]];}
  }
  if(plan)send({query:query(plan,rows,limit,offset,operationId)});else send({error:'invalid_arguments'});
}
