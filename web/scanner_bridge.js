(function (global) {
  'use strict';
  const states = new WeakMap();
  const formats = {dataMatrix: 'DataMatrix', ean13: 'EAN13', ean8: 'EAN8', upcA: 'UPCA', upcE: 'UPCE', code128: 'Code128', code39: 'Code39', itf: 'ITF', codabar: 'Codabar'};
  const roi = value => {
    if (!value) return {left:0,top:0,right:1,bottom:1};
    const clamp = n => Math.max(0,Math.min(1,Number(n)));
    const left=clamp(value.left),top=clamp(value.top),right=clamp(value.right),bottom=clamp(value.bottom);
    return right>left&&bottom>top?{left,top,right,bottom}:{left:0,top:0,right:1,bottom:1};
  };
  const normalize = (result,width,height,crop) => {
    let text=result.text;
    if(result.format==='UPCA'&&/^0\d{12}$/.test(text))text=text.slice(1);
    if(result.format==='UPCE') {let extra;try{extra=JSON.parse(result.extra||'{}');}catch(_){return null;}if(!/^\d{8}$/.test(extra.UPCE||''))return null;text=extra.UPCE;}
    const corners=Object.values(result.position||{}).map(p=>({x:p.x*(crop.scaleX||1)+crop.x,y:p.y*(crop.scaleY||1)+crop.y}));
    if(!text||corners.length!==4)return null;
    return {rawValue:text,format:result.format,corners,videoWidth:width,videoHeight:height};
  };
  global.opsScannerNormalizeResult=normalize;
  const resumeIfPaused=(video,current)=>{
    if(!current()||global.document?.hidden||!video.paused)return false;
    try {Promise.resolve(video.play()).catch(error=>{if(current())console.warn('Scanner video could not resume:',error.message);});return true;}
    catch(error){if(current())console.warn('Scanner video could not resume:',error.message);return false;}
  };
  global.opsScannerStop=video=>{
    const s=states.get(video);if(!s)return;
    s.active=false;clearTimeout(s.timer);s.worker?.terminate();s.reject?.(new Error('Camera stopped.'));s.reject=null;
    s.cancelMetadata?.();video.removeEventListener('pause',s.resume);s.stream?.getTracks().forEach(t=>t.stop());video.srcObject=null;states.delete(video);
  };
  global.opsScannerStart=async(video,optionsJson,callback)=>{
    global.opsScannerStop(video);
    const options=JSON.parse(optionsJson);
    const s={active:true,stream:null,window:roi(options.window),windowReady:options.window!=null,timer:0,worker:null,reject:null,resume:null};
    states.set(video,s);
    const current=()=>s.active&&states.get(video)===s;
    try {
      const stream=await navigator.mediaDevices.getUserMedia({audio:false,video:{facingMode:{ideal:'environment'},width:{ideal:1920},height:{ideal:1080}}});
      if(!current()){stream.getTracks().forEach(t=>t.stop());throw new Error('Camera start cancelled.');}
      s.stream=stream;
      const metadata=new Promise((resolve,reject)=>{
        const finish=error=>{clearTimeout(timeout);video.onloadedmetadata=null;s.cancelMetadata=null;error?reject(error):resolve();};
        const timeout=setTimeout(()=>finish(new Error('Camera metadata timed out.')),8000);
        s.cancelMetadata=()=>finish(new Error('Camera start cancelled.'));
        video.onloadedmetadata=()=>finish();
      });
      video.srcObject=stream;await metadata;await video.play();
      if(!current())throw new Error('Camera start cancelled.');
      s.resume=()=>resumeIfPaused(video,current);video.addEventListener('pause',s.resume);
      s.worker=new Worker('/scanner_decode_worker.js');
      const canvas=document.createElement('canvas');
      const context=canvas.getContext('2d',{willReadFrequently:true});
      const decode=async()=>{
        if(!current())return;
        try {
          if(video.paused){resumeIfPaused(video,current);return;}
          if(s.windowReady&&video.videoWidth>0&&!document.hidden){
            const w=video.videoWidth,h=video.videoHeight,win=s.window;
            const x=Math.floor(w*win.left),y=Math.floor(h*win.top);
            const cw=Math.max(1,Math.floor(w*(win.right-win.left))),ch=Math.max(1,Math.floor(h*(win.bottom-win.top)));
            const scale=Math.min(1,1280/Math.max(cw,ch));
            const dw=Math.max(1,Math.round(cw*scale)),dh=Math.max(1,Math.round(ch*scale));
            if(canvas.width!==dw)canvas.width=dw;if(canvas.height!==dh)canvas.height=dh;
            context.drawImage(video,x,y,cw,ch,0,0,dw,dh);
            const pixels=context.getImageData(0,0,dw,dh);
            const results=await new Promise((resolve,reject)=>{
              s.reject=reject;
              s.worker.onmessage=e=>{s.reject=null;e.data.error?reject(new Error(e.data.error)):resolve(e.data.results);};
              s.worker.onerror=e=>{s.reject=null;reject(new Error(e.message));};
              s.worker.postMessage({buffer:pixels.data.buffer,width:dw,height:dh,maxSymbols:12,formats:(options.formats||[]).map(n=>formats[n]).filter(Boolean)},[pixels.data.buffer]);
            });
            if(current()){
              // Todos os códigos da imagem; uma imagem vazia também é enviada
              // (uma vez) para as molduras saberem que os códigos saíram.
              const codes=results.map(r=>normalize(r,w,h,{x,y,scaleX:cw/dw,scaleY:ch/dh})).filter(Boolean);
              if(codes.length||s.lastCount){callback(JSON.stringify({videoWidth:w,videoHeight:h,codes}));}
              s.lastCount=codes.length;
            }
          }
        } catch(error) {if(current())console.warn('Scanner frame could not be decoded:',error.message);}
        finally {if(current())s.timer=setTimeout(decode,30);}
      };
      s.timer=setTimeout(decode,0);
      return JSON.stringify({width:video.videoWidth,height:video.videoHeight,torch:false,numberOfCameras:null});
    } catch(error){if(current())global.opsScannerStop(video);throw error;}
  };
  global.opsScannerSetWindow=(video,json)=>{const s=states.get(video);if(s){s.window=roi(JSON.parse(json));s.windowReady=true;}};
  if(typeof module!=='undefined')module.exports={roi,normalize,resumeIfPaused};
})(globalThis);
