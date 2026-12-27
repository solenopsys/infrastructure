const MAX_WAIT=15000;
function waitFor(target:HTMLMediaElement, success:string):Promise<void>{
  return new Promise((resolve,reject)=>{
    const timer=setTimeout(()=>finish(new Error('Timed out while reading video')),MAX_WAIT);
    const ok=()=>finish(),fail=()=>finish(new Error('This browser cannot decode the video'));
    function finish(error?:Error){clearTimeout(timer);target.removeEventListener(success,ok);target.removeEventListener('error',fail);error?reject(error):resolve();}
    target.addEventListener(success,ok,{once:true});target.addEventListener('error',fail,{once:true});
  });
}
function jpeg(source:CanvasImageSource,width:number,height:number):Promise<Uint8Array>{
  if(!width||!height)throw new Error('Media has no picture');
  const canvas=document.createElement('canvas');canvas.width=480;canvas.height=270;
  const ctx=canvas.getContext('2d');if(!ctx)throw new Error('Could not create thumbnail');
  const scale=Math.max(canvas.width/width,canvas.height/height);const w=canvas.width/scale,h=canvas.height/scale;
  ctx.drawImage(source,(width-w)/2,(height-h)/2,w,h,0,0,canvas.width,canvas.height);
  return new Promise((resolve,reject)=>canvas.toBlob(async blob=>blob?resolve(new Uint8Array(await blob.arrayBuffer())):reject(new Error('Could not encode thumbnail')),'image/jpeg',0.8));
}
export async function makeThumbnail(file:File,mime:string):Promise<{bytes:Uint8Array;duration:number|null}>{
  const url=URL.createObjectURL(file);
  try{
    if(mime.startsWith('image/')){
      const image=new Image();image.src=url;await image.decode();return {bytes:await jpeg(image,image.naturalWidth,image.naturalHeight),duration:null};
    }
    const video=document.createElement('video');video.preload='auto';video.muted=true;video.playsInline=true;
    const loaded=waitFor(video,'loadeddata');video.src=url;await loaded;
    if(video.duration>1&&Number.isFinite(video.duration)){const sought=waitFor(video,'seeked');video.currentTime=Math.min(1,video.duration/4);await sought;}
    return {bytes:await jpeg(video,video.videoWidth,video.videoHeight),duration:Number.isFinite(video.duration)?video.duration:null};
  }finally{URL.revokeObjectURL(url);}
}
