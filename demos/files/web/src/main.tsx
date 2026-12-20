import React,{useEffect,useMemo,useRef,useState,useSyncExternalStore} from 'react';
import {createRoot} from 'react-dom/client';
import {createInfinity} from '../../../../platform/converged/core/src/infinity';
import {createInfinityView} from '../../../../platform/converged/core/src/react';
import {createRegistry,defineSurface} from '../../../../platform/converged/core/src/surface';
import {initCore,generateCSS} from '../../../../platform/converged/core/src/wasm';
import {putObject} from './transfer';
import {downloadFile, type DownloadProgress} from './download';

const InfinityView=createInfinityView(React);
type Entry={id:string;parent:string;name:string;kind:'file'|'folder';meta:string;size:string;mime:string;created:string};
type Transfer={id:string;name:string;file:File;parent:string;created:string;read:number;total:number;status:'queued'|'uploading'|'saving'|'done'|'error'|'cancelled';error?:string};
type Download = {id:string;name:string;status:'choosing'|'metadata'|'downloading'|'saving'|'saved'|'started'|'error'|'cancelled';progress?:DownloadProgress;error?:string;url?:string};
async function json(path:string, init?:RequestInit) {
  const response=await fetch(path,init);const data=await response.json();
  if(!response.ok)throw new Error(data.error||`HTTP ${response.status}`);return data;
}
function formatSize(value:number){if(value<1024)return `${value} B`;if(value<1048576)return `${(value/1024).toFixed(1)} KB`;if(value<1073741824)return `${(value/1048576).toFixed(1)} MB`;return `${(value/1073741824).toFixed(2)} GB`;}
async function createFolder(name:string,parent:string) {
  const id=crypto.randomUUID();
  const meta=await putObject({schema:'files/folder-v1',name});
  await json('/api/entries',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({id,parent,name,kind:'folder',meta,created:new Date().toISOString()})});
  return id;
}
async function findFolder(parent:string,name:string):Promise<string|undefined> {
  let offset=0;
  while(true) {
    const page=await json(`/api/entries?${new URLSearchParams({parent,limit:'100',offset:String(offset)})}`);
    const found=page.items.find((item:Entry)=>item.kind==='folder'&&item.name===name);
    if(found)return found.id;
    offset+=page.items.length;if(page.items.length===0||offset>=page.total)return;
  }
}
function App(){
  const [path,setPath]=useState([{id:'root',name:'My files'}]);const parent=path[path.length-1].id;
  const [transfers,setTransfers]=useState<Transfer[]>([]);const transfersRef=useRef<Transfer[]>([]);
  const [downloads,setDownloads]=useState<Download[]>([]);const downloadControllers=useRef(new Map<string,AbortController>());
  const downloadUrls=useRef(new Set<string>());
  useEffect(()=>()=>{for(const controller of downloadControllers.current.values())controller.abort();for(const url of downloadUrls.current)URL.revokeObjectURL(url);},[]);
  const workers=useRef(new Map<string,Worker>());const [selected,setSelected]=useState<Entry|null>(null);const [error,setError]=useState('');const [busy,setBusy]=useState(false);const [drag,setDrag]=useState(false);
  const picker=useRef<HTMLInputElement>(null),folderPicker=useRef<HTMLInputElement>(null);
  const table=useMemo(()=>createInfinity<Entry>({id:'files.entries',key:r=>r.id,pageSize:30,columns:[
    {id:'name',title:'Name',value:r=>`${r.kind==='folder'?'▸':'·'}  ${r.name}`},
    {id:'type',title:'Type',value:r=>r.kind==='folder'?'Folder':r.mime||'File'},
    {id:'size',title:'Size',value:r=>r.kind==='folder'?'—':formatSize(Number(r.size))},
    {id:'created',title:'Added',value:r=>r.created?new Date(r.created).toLocaleDateString():'—'},
  ],load:({offset,limit,filters})=>json(`/api/entries?${new URLSearchParams({parent:filters.parent||'root',offset:String(offset),limit:String(limit)})}`)}),[]);
  const surface=useMemo(()=>{const s=defineSurface({id:'files',title:'Files',components:{InfinityView},projections:{entries:table}});const r=createRegistry();r.register(s);return r.get(s.id) as typeof s;},[table]);
  const listing=useSyncExternalStore(table.state.subscribe,table.state.get,table.state.get);
  useEffect(()=>{void table.setFilters({parent});setSelected(null);return()=>table.dispose();},[parent,table]);
  function update(id:string,patch:Partial<Transfer>){transfersRef.current=transfersRef.current.map(t=>t.id===id?{...t,...patch}:t);setTransfers([...transfersRef.current]);}
  function pump(){
    while(workers.current.size<3){
      const next=transfersRef.current.find(t=>t.status==='queued');if(!next)return;
      const worker=new Worker('/transfer.worker.js',{type:'module'});workers.current.set(next.id,worker);update(next.id,{status:'uploading'});
      worker.onmessage=event=>{const m=event.data;if(m.type==='progress')update(next.id,{read:m.read});
        if(m.type==='phase')update(next.id,{status:'saving'});
        if(m.type==='complete'||m.type==='error'){
          const prior=transfersRef.current.find(t=>t.id===next.id);
          update(next.id,{status:m.type==='complete'?'done':prior?.status==='cancelled'?'cancelled':'error',error:m.error});
          worker.terminate();workers.current.delete(next.id);void table.refresh();pump();
        }
      };
      worker.onerror=event=>{update(next.id,{status:'error',error:event.message});worker.terminate();workers.current.delete(next.id);pump();};
      worker.postMessage({type:'start',id:next.id,parent:next.parent,file:next.file,created:next.created});
    }
  }
  async function enqueue(files:File[]){
    if(!files.length)return;setError('');setBusy(true);
    const folders=new Map<string,string>();const queued:Transfer[]=[];
    try {
      for(const file of files){
        let dir=parent;let key='';const components=(file.webkitRelativePath||'').split('/').filter(Boolean);components.pop();
        for(const name of components){key+=(key?'/':'')+name;const cached=folders.get(key);if(cached){dir=cached;continue;}
          dir=(await findFolder(dir,name))||await createFolder(name,dir);folders.set(key,dir);
        }
        queued.push({id:crypto.randomUUID(),name:file.name,file,parent:dir,created:new Date().toISOString(),read:0,total:file.size,status:'queued'});
      }
      transfersRef.current=[...transfersRef.current,...queued];setTransfers([...transfersRef.current]);void table.refresh();pump();
    }catch(e){setError(e instanceof Error?e.message:String(e));}finally{setBusy(false);}
  }
  function select(row:Entry){setSelected(row);if(row.kind==='folder')setPath(current=>current[current.length-1].id===row.parent?[...current,{id:row.id,name:row.name}]:current);}
  async function makeFolder(){const name=prompt('Folder name');if(!name)return;try{setBusy(true);await createFolder(name,parent);await table.refresh();}catch(e){setError(e instanceof Error?e.message:String(e));}finally{setBusy(false);}}
  async function deleteSelected(){if(!selected)return;if(!confirm(`Delete ${selected.name}?`))return;try{await json(`/api/entries/${selected.id}`,{method:'DELETE'});setSelected(null);await table.refresh();}catch(e){setError(e instanceof Error?e.message:String(e));}}
  async function saveSelected(){
    if(!selected||selected.kind!=='file')return;
    const entry=selected;const id=crypto.randomUUID();const controller=new AbortController();
    downloadControllers.current.set(id,controller);
    setDownloads(current=>[...current,{id,name:entry.name,status:'choosing'}]);setError('');
    const updateDownload=(patch:Partial<Download>)=>setDownloads(current=>current.map(item=>item.id===id?{...item,...patch}:item));
    try {
      let handle:any;
      if(typeof (window as any).showSaveFilePicker==='function'){
        try {handle=await (window as any).showSaveFilePicker({suggestedName:entry.name});}
        catch(e){if((e as Error)?.name==='AbortError')throw e;}
      }
      const result=await downloadFile(entry,{handle,signal:controller.signal,onProgress:progress=>updateDownload({status:progress.stage,progress})});
      if(result.kind==='saved')updateDownload({status:'saved'});
      else {
        const url=URL.createObjectURL(result.blob);downloadUrls.current.add(url);
        const anchor=document.createElement('a');anchor.href=url;anchor.download=entry.name;document.body.appendChild(anchor);anchor.click();anchor.remove();
        updateDownload({status:'started',url});
      }
    }catch(e){updateDownload({status:(e as Error)?.name==='AbortError'?'cancelled':'error',error:(e as Error)?.name==='AbortError'?undefined:e instanceof Error?e.message:String(e)});}
    finally{downloadControllers.current.delete(id);}
  }
  function dismissDownload(item:Download){if(item.url){URL.revokeObjectURL(item.url);downloadUrls.current.delete(item.url);}setDownloads(current=>current.filter(value=>value.id!==item.id));}
  function cancel(t:Transfer){
    const worker=workers.current.get(t.id);
    if(worker){worker.terminate();workers.current.delete(t.id);}
    update(t.id,{status:'cancelled'});pump();
  }
  function retry(t:Transfer){update(t.id,{status:'queued',read:0,error:undefined});pump();}
  return <main onDragOver={e=>{e.preventDefault();setDrag(true);}} onDragLeave={e=>{if(!e.currentTarget.contains(e.relatedTarget as Node))setDrag(false);}} onDrop={e=>{e.preventDefault();setDrag(false);void enqueue(Array.from(e.dataTransfer.files));}}>
    <header><div><small>CONVERGED</small><h1>Files</h1><p>Your files, in one place.</p></div><div className="header-actions"><button onClick={()=>void makeFolder()} disabled={busy}>New folder</button><button onClick={()=>folderPicker.current?.click()} disabled={busy}>Upload folder</button><button className="primary" onClick={()=>picker.current?.click()} disabled={busy}>Upload files</button></div></header>
    <input ref={picker} hidden type="file" multiple onChange={e=>{void enqueue(Array.from(e.target.files||[]));e.target.value='';}} />
    <input ref={folderPicker} hidden type="file" multiple {...({webkitdirectory:''} as any)} onChange={e=>{void enqueue(Array.from(e.target.files||[]));e.target.value='';}} />
    <nav className="breadcrumbs">{path.map((part,i)=><React.Fragment key={part.id}>{i>0&&<span>/</span>}<button onClick={()=>setPath(path.slice(0,i+1))}>{part.name}</button></React.Fragment>)}</nav>
    {error&&<p className="error" role="alert">{error}</p>}
    <section className={`workspace ${drag?'dragging':''}`}>
      {drag&&<div className="drop-hint">Drop files to upload</div>}
      <div className="section-head"><div><h2>{path[path.length-1].name}</h2><p>{listing.total} items</p></div><div className="actions"><button onClick={()=>void table.refresh()}>Refresh</button>{selected&&selected.kind==='file'&&<button onClick={()=>void saveSelected()}>Download</button>}{selected&&<button onClick={()=>void deleteSelected()}>Delete</button>}</div></div>
      <surface.components.InfinityView controller={surface.projections.entries} selectedKey={selected?.id} onSelect={select}/>
      {selected&&selected.kind==='file'&&<div className="details"><strong>{selected.name}</strong><span>{selected.mime} · {formatSize(Number(selected.size))}</span><code>{selected.meta}</code></div>}
    </section>
    {(transfers.length>0||downloads.length>0)&&<aside aria-label="Transfers"><div className="section-head"><div><h2>Transfers</h2>{transfers.length>0&&<p>{transfers.filter(t=>t.status==='done').length} of {transfers.length} uploads complete</p>}</div></div>
      {transfers.map(t=><div className="transfer" key={t.id}><div><strong>{t.name}</strong><span>{t.status==='uploading'?`${formatSize(t.read)} / ${formatSize(t.total)} read`:t.status}{t.error&&` · ${t.error}`}</span></div><div className="transfer-actions">{['queued','uploading'].includes(t.status)&&<button onClick={()=>cancel(t)}>Cancel</button>}{['error','cancelled'].includes(t.status)&&<button onClick={()=>retry(t)}>Retry</button>}</div><progress max={Math.max(t.total,1)} value={t.status==='done'?Math.max(t.total,1):t.read}/></div>)}
      {downloads.map(item=><div className="transfer" key={item.id}>
        <div><strong>Download · {item.name}</strong><span role={item.status==='error'?'alert':undefined}>
          {item.status==='choosing'?'Choose where to save':item.status==='metadata'?'Reading file information':item.status==='downloading'&&item.progress?`Downloading ${formatSize(item.progress.bytes)} / ${formatSize(item.progress.totalBytes)} · ${item.progress.blocks} / ${item.progress.totalBlocks} blocks`:item.status==='saving'?'Saving file…':item.status==='saved'?'Saved to the chosen location':item.status==='started'?'Download started · check your browser downloads':item.status==='error'?`Download failed · ${item.error}`:'Cancelled'}
        </span>{item.url&&<a href={item.url} download={item.name}>Download again</a>}</div>
        <div className="transfer-actions">{['metadata','downloading'].includes(item.status)&&<button onClick={()=>downloadControllers.current.get(item.id)?.abort()}>Cancel</button>}{['saved','started','error','cancelled'].includes(item.status)&&<button onClick={()=>dismissDownload(item)}>Dismiss</button>}</div>
        <progress aria-label={`Download ${item.name}`} max={Math.max(item.progress?.totalBytes||0,1)} value={item.status==='saved'||item.status==='started'?Math.max(item.progress?.totalBytes||0,1):item.progress?.bytes||0}/>
      </div>)}
    </aside>}
  </main>;
}
async function start(){await initCore();const style=document.createElement('style');style.textContent=generateCSS('rounded');document.head.append(style);createRoot(document.getElementById('root')!).render(<App/>);}
start().catch(error=>{document.getElementById('root')!.textContent=`Cannot start Converged: ${error.message}`;});
