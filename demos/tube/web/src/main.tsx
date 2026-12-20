import React,{useEffect,useMemo,useRef,useState,useSyncExternalStore} from 'react';
import {createRoot} from 'react-dom/client';
import {createInfinity} from '../../../../platform/converged/core/src/infinity';
import {createRegistry,defineSurface} from '../../../../platform/converged/core/src/surface';
import {initCore,generateCSS} from '../../../../platform/converged/core/src/wasm';
import {makeThumbnail} from './thumbnail';

type Post={id:string;title:string;kind:'image'|'video';mime:string;size:string;meta:string;thumbnail:string;created:string};
type Upload={phase:'idle'|'preparing'|'uploading'|'publishing'|'done'|'error'|'cancelled';uploaded:number;total:number;error?:string};
const allowed:Record<string,string>={'mp4':'video/mp4','webm':'video/webm','jpg':'image/jpeg','jpeg':'image/jpeg','png':'image/png','webp':'image/webp','gif':'image/gif'};
function mimeFor(file:File){const type=file.type.toLowerCase();return Object.values(allowed).includes(type)?type:allowed[file.name.split('.').pop()?.toLowerCase()||'']||'';}
async function api(path:string,init?:RequestInit){const response=await fetch(path,init);const body=await response.json();if(!response.ok)throw new Error(body.error||`HTTP ${response.status}`);return body;}
function bytes(value:number){if(value<1024)return `${value} B`;if(value<1048576)return `${(value/1024).toFixed(1)} KB`;if(value<1073741824)return `${(value/1048576).toFixed(1)} MB`;return `${(value/1073741824).toFixed(2)} GB`;}
function App(){
  const [file,setFile]=useState<File|null>(null),[title,setTitle]=useState(''),[active,setActive]=useState<Post|null>(null);
  const [upload,setUpload]=useState<Upload>({phase:'idle',uploaded:0,total:0});const worker=useRef<Worker|null>(null);const input=useRef<HTMLInputElement>(null);
  const table=useMemo(()=>createInfinity<Post>({id:'tube.feed',key:p=>p.id,columns:[],pageSize:30,load:({offset,limit})=>api(`/api/items?${new URLSearchParams({offset:String(offset),limit:String(limit)})}`)}),[]);
  const surface=useMemo(()=>{const definition=defineSurface({id:'tube',title:'Tube',components:{},projections:{feed:table}});const registry=createRegistry();registry.register(definition);return registry.get(definition.id) as typeof definition;},[table]);
  const feed=useSyncExternalStore(surface.projections.feed.state.subscribe,surface.projections.feed.state.get,surface.projections.feed.state.get);
  useEffect(()=>{void table.refresh();return()=>{table.dispose();worker.current?.terminate();};},[table]);
  useEffect(()=>{if(!active)return;const close=(e:KeyboardEvent)=>{if(e.key==='Escape')setActive(null);};window.addEventListener('keydown',close);return()=>window.removeEventListener('keydown',close);},[active]);
  const busy=['preparing','uploading','publishing'].includes(upload.phase);
  async function start(){
    if(!file||busy)return;
    const name=title.trim(),mime=mimeFor(file);
    if(!name){setUpload({phase:'error',uploaded:0,total:file.size,error:'Add a title.'});return;}
    if(new TextEncoder().encode(name).length>480){setUpload({phase:'error',uploaded:0,total:file.size,error:'Title is too long.'});return;}
    if(!mime){setUpload({phase:'error',uploaded:0,total:file.size,error:'Choose an MP4, WebM, JPEG, PNG, WebP or GIF file.'});return;}
    if(!file.size){setUpload({phase:'error',uploaded:0,total:0,error:'The selected file is empty.'});return;}
    if(Math.ceil(file.size/(1024*1024))*96>900000){setUpload({phase:'error',uploaded:0,total:file.size,error:'This file is too large for one metadata block.'});return;}
    setUpload({phase:'preparing',uploaded:0,total:file.size});
    try{
      const thumb=await makeThumbnail(file,mime);
      const process=new Worker('/transfer.worker.js',{type:'module'});worker.current=process;
      process.onmessage=event=>{const message=event.data;
        if(message.type==='progress')setUpload({phase:'uploading',uploaded:message.uploaded,total:file.size});
        if(message.type==='phase')setUpload({phase:'publishing',uploaded:file.size,total:file.size});
        if(message.type==='complete'){process.terminate();worker.current=null;setUpload({phase:'done',uploaded:file.size,total:file.size});setFile(null);setTitle('');if(input.current)input.current.value='';void table.refresh();}
        if(message.type==='error'){process.terminate();worker.current=null;setUpload({phase:'error',uploaded:0,total:file.size,error:message.error});}
      };
      process.onerror=event=>{process.terminate();worker.current=null;setUpload({phase:'error',uploaded:0,total:file.size,error:event.message});};
      setUpload({phase:'uploading',uploaded:0,total:file.size});
      process.postMessage({id:crypto.randomUUID(),title:name,created:new Date().toISOString(),file,mime,thumbnail:thumb.bytes,duration:thumb.duration});
    }catch(error){setUpload({phase:'error',uploaded:0,total:file.size,error:error instanceof Error?error.message:String(error)});}
  }
  function cancel(){worker.current?.terminate();worker.current=null;setUpload({phase:'cancelled',uploaded:0,total:file?.size||0});}
  return <div className="shell"><header className="topbar"><a className="brand" href="/" aria-label="Tube home"><span className="brand-mark">▶</span><span>tube<span className="brand-dot">.</span></span></a><span className="top-note">A little space for things worth seeing.</span><span className="network"><i/> CONVERGED</span></header>
    <main><section className="intro"><div><span className="eyebrow">YOUR MEDIA, TOGETHER</span><h1>A place to <em>share</em><br/>what you see.</h1><p>A simple home for your videos and photographs.</p></div><div className="intro-index"><span>01 / COLLECTION</span><strong>{String(feed.total).padStart(2,'0')}</strong><span>moments saved</span></div></section>
      <section className="upload-panel"><div className="upload-heading"><div className="upload-symbol">↑</div><div><h2>Share something</h2><p>Choose a video or image and give it a name.</p></div></div>
        <div className="upload-form"><label className="file-pick"><span>{file?'CHANGE FILE':'CHOOSE FILE'}</span><strong>{file?file.name:'Select from your device'}</strong><input ref={input} type="file" accept="video/mp4,video/webm,image/jpeg,image/png,image/webp,image/gif" disabled={busy} onChange={e=>{setFile(e.target.files?.[0]||null);setUpload({phase:'idle',uploaded:0,total:0});}}/></label>
          <label className="title-field"><span>TITLE</span><input value={title} disabled={busy} placeholder="Give it a title" maxLength={120} onChange={e=>setTitle(e.target.value)}/></label><button className="publish" disabled={!file||busy} onClick={()=>void start()}>{busy?'Uploading…':'Upload'} <b>↗</b></button></div>
        {upload.phase!=='idle'&&<div className={`upload-status ${upload.phase==='error'?'is-error':''}`} role={upload.phase==='error'?'alert':'status'}><span>{upload.phase==='preparing'?'Creating thumbnail…':upload.phase==='uploading'?`Uploading ${bytes(upload.uploaded)} / ${bytes(upload.total)}`:upload.phase==='publishing'?'Publishing…':upload.phase==='done'?'Published successfully':upload.phase==='cancelled'?'Upload cancelled':upload.error}</span>{upload.phase==='uploading'&&<button className="cancel" onClick={cancel}>Cancel</button>}{busy&&<progress max={Math.max(upload.total,1)} value={upload.uploaded} aria-label="Upload progress"/>}</div>}
      </section>
      <section className="feed"><div className="section-title"><div><span className="eyebrow">THE COLLECTION</span><h2>All uploads <span>({feed.total})</span></h2></div><button className="refresh" onClick={()=>void table.refresh()}>Refresh ↻</button></div>
        {feed.error&&<div className="empty" role="alert">Could not load the feed: {feed.error}</div>}
        {!feed.error&&feed.initialized&&feed.items.length===0&&<div className="empty"><strong>Nothing here yet.</strong><span>Be the first to share a moment.</span></div>}
        <div className="grid">{feed.items.map((post,i)=><button className="card" key={post.id} onClick={()=>setActive(post)}><div className="cover"><img src={`/api/thumb/${post.id}`} alt="" loading="lazy"/>{post.kind==='video'&&<span className="play" aria-hidden="true">▶</span>}<span className="type-badge">{post.kind==='video'?'VIDEO':'PHOTO'}</span></div><div className="card-meta"><div><strong>{post.title}</strong><span>{post.created?new Date(post.created).toLocaleDateString():''} · {bytes(Number(post.size))}</span></div><span className="card-arrow">↗</span></div><span className="card-index">{String(i+1).padStart(2,'0')}</span></button>)}</div>
        {feed.loading&&<p className="loading">Loading…</p>}{feed.hasMore&&feed.initialized&&<button className="more" disabled={feed.loading} onClick={()=>void table.loadMore()}>Load more</button>}
      </section></main>
    {active&&<div className="overlay" onClick={()=>setActive(null)}><div className="viewer" role="dialog" aria-modal="true" aria-label={active.title} onClick={e=>e.stopPropagation()}><div className="viewer-top"><span>{active.kind==='video'?'VIDEO':'PHOTO'} / {active.title}</span><button onClick={()=>setActive(null)} aria-label="Close">×</button></div><div className="media">{active.kind==='video'?<video key={active.id} controls autoPlay playsInline preload="metadata" poster={`/api/thumb/${active.id}`} src={`/api/media/${active.id}`}/>:<img src={`/api/media/${active.id}`} alt={active.title}/>}</div><div className="viewer-bottom"><div><h2>{active.title}</h2><p>{active.created?new Date(active.created).toLocaleString():''} · {bytes(Number(active.size))}</p></div><span>CONVERGED / TUBE</span></div></div></div>}
  </div>;
}
async function start(){await initCore();const style=document.createElement('style');style.textContent=generateCSS('rounded');document.head.append(style);createRoot(document.getElementById('root')!).render(<App/>);}
start().catch(error=>{document.getElementById('root')!.textContent=`Cannot start Converged: ${error.message}`;});
