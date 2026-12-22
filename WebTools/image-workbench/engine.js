'use strict';
const ImageEngine = (() => {
  const maxPixels = 40_000_000, maxSide = 16384;
  function canvas(w,h) { w=Math.round(w);h=Math.round(h); if(!Number.isFinite(w)||!Number.isFinite(h)||w<1||h<1||w>maxSide||h>maxSide||w*h>maxPixels) throw Error('image_too_large'); const c=document.createElement('canvas'); c.width=w;c.height=h;return c; }
  function cropRect(w,h,ratio,x=.5,y=.5){let cw=w,ch=h;if(ratio){if(w/h>ratio)cw=Math.max(1,Math.round(h*ratio));else ch=Math.max(1,Math.round(w/ratio));}return {x:Math.round((w-cw)*Math.max(0,Math.min(1,x))),y:Math.round((h-ch)*Math.max(0,Math.min(1,y))),w:cw,h:ch};}
  function selection(img,o){let base=cropRect(img.width,img.height,o.ratio,0,0),w=base.w,h=base.h;if(o.customCrop){w=o.cropWidth;h=o.cropHeight;if(w>img.width||h>img.height)throw Error('crop_outside')}else{let scale=Math.max(0,Math.min(1,o.cropScale??1));w=Math.max(1,Math.round(w*scale));h=Math.max(1,Math.round(h*scale))}return {x:Math.round((img.width-w)*Math.max(0,Math.min(1,o.cropX))),y:Math.round((img.height-h)*Math.max(0,Math.min(1,o.cropY))),w,h};}
  function mime(format){return {jpg:'image/jpeg',png:'image/png',webp:'image/webp'}[format];}
  let webpEncoder;
  async function encode(c,format,quality){let type=mime(format);const blob=await new Promise(resolve=>c.toBlob(resolve,type,quality));if(blob&&blob.type===type)return blob;if(format!=='webp'||!window.WebPEncoderFactory||!window.webpWasmBase64)throw Error('format_unavailable');
    if(!webpEncoder){let raw=atob(window.webpWasmBase64),bytes=Uint8Array.from(raw,c=>c.charCodeAt(0));webpEncoder=window.WebPEncoderFactory({wasmBinary:bytes,noInitialRun:true});}
    const encoder=await webpEncoder, data=c.getContext('2d').getImageData(0,0,c.width,c.height);
    const options={quality:quality*100,target_size:0,target_PSNR:0,method:4,sns_strength:50,filter_strength:60,filter_sharpness:0,filter_type:1,partitions:0,segments:4,pass:1,show_compressed:0,preprocessing:0,autofilter:0,partition_limit:0,alpha_compression:1,alpha_filtering:1,alpha_quality:100,lossless:0,exact:0,image_hint:0,emulate_jpeg_size:0,thread_level:0,low_memory:0,near_lossless:100,use_delta_palette:0,use_sharp_yuv:0};
    const result=encoder.encode(data.data,c.width,c.height,options);if(!result)throw Error('format_unavailable');return new Blob([result],{type:'image/webp'});
  }
  function drawCover(ctx,img,x,y,w,h){const r=cropRect(img.width,img.height,w/h);ctx.drawImage(img,r.x,r.y,r.w,r.h,x,y,w,h);}
  function fill(ctx,w,h,color){if(color!=='transparent'){ctx.fillStyle=color;ctx.fillRect(0,0,w,h)}}
  function drawWater(ctx,w,h,opt){let img=opt.waterImage;let isImage=opt.waterKind==='image';if(isImage&&!img)throw Error('watermark_missing');if(!isImage&&!opt.text.trim())throw Error('watermark_missing');let size=Math.max(isImage?1:8,Math.round(w*opt.waterSize/100));ctx.save();ctx.globalAlpha=opt.opacity/100;ctx.font=`${size}px -apple-system, sans-serif`;ctx.fillStyle=opt.color;ctx.textBaseline='middle';let ww=isImage?size:ctx.measureText(opt.text).width, wh=isImage?ww*img.height/img.width:size*1.3;const margin=Math.max(8,w*.025);function draw(x,y){if(isImage)ctx.drawImage(img,x,y,ww,wh);else ctx.fillText(opt.text,x,y+wh/2)}if(opt.position==='tile'){for(let y=margin;y<h;y+=wh+margin*3)for(let x=margin;x<w;x+=ww+margin*3)draw(x,y)}else{let parts=opt.position.split('-'),x=parts[1]==='left'?margin:parts[1]==='right'?w-ww-margin:(w-ww)/2,y=parts[0]==='top'?margin:parts[0]==='bottom'?h-wh-margin:(h-wh)/2;draw(x,y)}ctx.restore();}
  function renderSingle(img,tool,o){let w=img.width,h=img.height,r,c,ctx,rotationScale=1;if(tool==='crop'||tool==='grid'){r=selection(img,o);c=canvas(r.w,r.h);c.getContext('2d').drawImage(img,r.x,r.y,r.w,r.h,0,0,r.w,r.h);return c}
    if(tool==='resize'){
      if(o.resizeMode==='percent'){
        w=img.width*o.percent/100;
        h=img.height*o.percent/100;
      }else if(o.lock&&o.resizeAnchor==='height'){
        h=o.height;
        w=h*img.width/img.height;
      }else{
        w=o.width;
        h=o.lock?w*img.height/img.width:o.height;
      }
      const scale=o.enlarge?1:Math.min(1,img.width/w,img.height/h);
      w=Math.max(1,Math.round(w*scale));
      h=Math.max(1,Math.round(h*scale));
    }
    if(tool==='flip'){let a=o.rotation*Math.PI/180,cos=Math.abs(Math.cos(a)),sin=Math.abs(Math.sin(a));if(cos<1e-10)cos=0;if(sin<1e-10)sin=0;if(Math.abs(cos-1)<1e-10)cos=1;if(Math.abs(sin-1)<1e-10)sin=1;w=Math.ceil(img.width*cos+img.height*sin);h=Math.ceil(img.width*sin+img.height*cos);let rw=w,rh=h;rotationScale=Math.min(1,maxSide/w,maxSide/h,Math.sqrt(maxPixels/(w*h)));w=Math.max(1,Math.floor(w*rotationScale));h=Math.max(1,Math.floor(h*rotationScale));rotationScale=Math.min(w/rw,h/rh)}c=canvas(w,h);ctx=c.getContext('2d');if(tool==='flip'){ctx.translate(w/2,h/2);ctx.scale(rotationScale,rotationScale);ctx.rotate(o.rotation*Math.PI/180);ctx.scale(o.flipH?-1:1,o.flipV?-1:1);ctx.drawImage(img,-img.width/2,-img.height/2)}else ctx.drawImage(img,0,0,w,h);if(tool==='watermark')drawWater(ctx,w,h,o);return c;}
  function combine(items,tool,o){let imgs=items.map(x=>x.image),c,ctx;if(!imgs.length)throw Error('no_selection');if(tool==='stitch'){let vertical=o.direction==='vertical',gap=o.gap,common=Math.min(...imgs.map(i=>vertical?i.width:i.height));let sizes=imgs.map(i=>{let scale=common/(vertical?i.width:i.height);return {w:i.width*scale,h:i.height*scale}});let w=vertical?common:sizes.reduce((sum,i)=>sum+i.w,0)+gap*(imgs.length-1),h=vertical?sizes.reduce((sum,i)=>sum+i.h,0)+gap*(imgs.length-1):common;let scale=Math.min(1,maxSide/w,maxSide/h,Math.sqrt(maxPixels/(w*h))),outW=Math.max(1,Math.floor(w*scale)),outH=Math.max(1,Math.floor(h*scale));c=canvas(outW,outH);ctx=c.getContext('2d');ctx.scale(outW/w,outH/h);fill(ctx,w,h,o.background);let offset=0;imgs.forEach((img,i)=>{let size=sizes[i];ctx.drawImage(img,vertical?0:offset,vertical?offset:0,size.w,size.h);offset+=(vertical?size.h:size.w)+gap});return c}
    let n=imgs.length,cols=Math.ceil(Math.sqrt(n)),rows=Math.ceil(n/cols),side=600,gap=o.gap;c=canvas(cols*side+(cols+1)*gap,rows*side+(rows+1)*gap);ctx=c.getContext('2d');fill(ctx,c.width,c.height,o.background);imgs.forEach((img,i)=>{let x=gap+(i%cols)*(side+gap),y=gap+Math.floor(i/cols)*(side+gap);ctx.save();if(o.shape==='circle'){ctx.beginPath();ctx.arc(x+side/2,y+side/2,side/2,0,Math.PI*2);ctx.clip()}if(o.shape==='heart'){ctx.beginPath();ctx.moveTo(x+side/2,y+side*.89);ctx.bezierCurveTo(x+side*.42,y+side*.8,x,y+side*.58,x,y+side*.3);ctx.bezierCurveTo(x,y+side*.05,x+side*.32,y-side*.04,x+side/2,y+side*.2);ctx.bezierCurveTo(x+side*.68,y-side*.04,x+side,y+side*.05,x+side,y+side*.3);ctx.bezierCurveTo(x+side,y+side*.58,x+side*.58,y+side*.8,x+side/2,y+side*.89);ctx.closePath();ctx.clip()}drawCover(ctx,img,x,y,side,side);ctx.restore()});return c;}
  function split(c){let pieces=[];for(let row=0;row<3;row++)for(let col=0;col<3;col++){let x=Math.floor(c.width*col/3),y=Math.floor(c.height*row/3),x2=Math.floor(c.width*(col+1)/3),y2=Math.floor(c.height*(row+1)/3),p=canvas(x2-x,y2-y);p.getContext('2d').drawImage(c,x,y,x2-x,y2-y,0,0,x2-x,y2-y);pieces.push(p)}return pieces;}
  async function targetEncode(c,format,kb){let target=kb*1024,low=.01,high=1,best=null,smallest=null;for(let i=0;i<9;i++){let q=i===0?low:(low+high)/2,blob=await encode(c,format,q);if(!smallest||blob.size<smallest.size)smallest=blob;if(blob.size<=target){best=blob;low=q}else high=q}return {blob:best||smallest,unmet:!best};}
  return {canvas,cropRect,selection,mime,encode,renderSingle,combine,split,targetEncode,maxPixels};
})();

if (typeof module !== 'undefined' && module.exports) module.exports = ImageEngine;
