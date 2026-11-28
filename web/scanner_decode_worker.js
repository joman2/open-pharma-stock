'use strict';
importScripts('/zxing/reader.js');
ZXingWASM.prepareZXingModule({overrides:{locateFile:path=>path.endsWith('.wasm')?'/zxing/reader.wasm':path}});
self.onmessage=async({data})=>{
  try {
    const image=new ImageData(new Uint8ClampedArray(data.buffer),data.width,data.height);
    const results=await ZXingWASM.readBarcodes(image,{formats:data.formats,tryHarder:true,textMode:'Plain',maxNumberOfSymbols:data.maxSymbols||1});
    self.postMessage({results:results.map(r=>({text:r.text,format:r.format,extra:r.extra,position:r.position}))});
  } catch(error){self.postMessage({error:String(error.message||error)});}
};
