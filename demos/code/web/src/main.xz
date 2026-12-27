import React, {useEffect, useMemo, useState, useSyncExternalStore} from 'react';
import {createRoot} from 'react-dom/client';
import {createInfinity} from '../../../../platform/converged/core/src/infinity';
import {createInfinityView} from '../../../../platform/converged/core/src/react';
import {initCore, generateCSS} from '../../../../platform/converged/core/src/wasm';
import {createRegistry, defineSurface} from '../../../../platform/converged/core/src/surface';
const Infinity = createInfinityView(React);
type Commit = {id:string; repository:string; parent:string; tree:string; author:string; message:string; time_ns:string};
type Entry = {name:string; kind:string; hash:string};
async function api(path:string) { const response = await fetch(path); const data = await response.json(); if (!response.ok) throw new Error(data.error || 'Request failed'); return data; }
function App() {
  const [repository, setRepository] = useState('demo');
  const [input, setInput] = useState('demo');
  const [commit, setCommit] = useState<Commit | null>(null);
  const [path, setPath] = useState<{name:string; hash:string}[]>([]);
  const [entries, setEntries] = useState<Entry[]>([]);
  const [file, setFile] = useState<{name:string; content:string} | null>(null);
  const [error, setError] = useState('');
  const table = useMemo(() => createInfinity<Commit>({id:'code.commits', key:r => r.id, columns:[
    {id:'message', title:'Commit', value:r=>r.message}, {id:'author', title:'Author', value:r=>r.author || '—'},
    {id:'id', title:'Hash', value:r=>r.id.slice(7,19)}, {id:'time', title:'Time', value:r=>new Date(Number(BigInt(r.time_ns)/1000000n)).toLocaleString()},
  ], load: async ({offset,limit,filters}) => api(`/api/commits?${new URLSearchParams({repo:filters.repo || 'demo',offset:String(offset),limit:String(limit)})}`)}), []);
  const surface = useMemo(() => {
    const definition = defineSurface({id:'code', title:'Code', components:{Infinity}, projections:{commits:table}});
    const registry = createRegistry(); registry.register(definition); return registry.get(definition.id) as typeof definition;
  }, [table]);
  const state = useSyncExternalStore(table.state.subscribe, table.state.get, table.state.get);
  useEffect(() => { void table.setFilters({repo:repository}); setCommit(null); setPath([]); setFile(null); return () => table.dispose(); }, [repository, table]);
  async function openTree(name:string, hash:string, trail:{name:string;hash:string}[]) {
    setError(''); try { const result = await api(`/api/tree?${new URLSearchParams({hash})}`); setEntries(result.entries); setPath([...trail,{name,hash}]); setFile(null); }
    catch(e) { setError(String(e)); }
  }
  function select(c:Commit) { setCommit(c); void openTree('/', c.tree, []); }
  async function openEntry(entry:Entry) {
    if (entry.kind === 'dir') return openTree(entry.name, entry.hash, path);
    try { const result = await api(`/api/file?${new URLSearchParams({hash:entry.hash})}`); setFile({name:entry.name,content:result.content}); setError(''); }
    catch(e) { setError(String(e)); }
  }
  return <main><header><div><small>CONVERGED / CODE</small><h1>Repository browser</h1></div><form onSubmit={e=>{e.preventDefault();setRepository(input)}}><input aria-label="Repository" value={input} onChange={e=>setInput(e.target.value)}/><button>Open</button></form></header>
    <section className="rounded"><h2>{repository} <span>Commit history</span></h2><p>{state.total} commits</p><surface.components.Infinity controller={surface.projections.commits} selectedKey={commit?.id} onSelect={select}/></section>
    {commit && <section><h2>{commit.message}</h2><p>{commit.id}</p><nav>{path.map((p,i)=><button key={p.hash} onClick={()=>void openTree(p.name,p.hash,path.slice(0,i))}>{p.name}</button>)}</nav>
      {error && <p role="alert">{error}</p>}{file ? <><h3>{file.name}</h3><pre>{file.content}</pre></> : <ul>{entries.map(e=><li key={e.name}><button onClick={()=>void openEntry(e)}>{e.kind === 'dir' ? '▸' : '·'} {e.name}</button></li>)}</ul>}</section>}
  </main>;
}
async function start() {
  await initCore();
  const style = document.createElement('style'); style.textContent = generateCSS('rounded'); document.head.append(style);
  createRoot(document.getElementById('root')!).render(<App/>);
}
start().catch(error => { document.getElementById('root')!.textContent = `Cannot start Converged: ${error.message}`; });
