/* Omni Universal Data & Signal Studio
 * Browser-first canonicalization and media/export layer.
 * Handles geospatial, weather, telemetry/scientific, audio/signal, encoded/binary,
 * CSV/JSON/NDJSON/GeoJSON/GPX/KML and generic numeric datasets.
 */
(function(){
'use strict';
const $=id=>document.getElementById(id);
const state={raw:null,sourceName:'',kind:'unknown',records:[],meta:{bytes:0,kind:'unknown',rows:0,numeric:[]},audio:null,animation:null,file:null};
let __udsBound=false,audioPreviewUrl=null,audioPreviewBuffer=null;

function esc(v){return String(v??'').replace(/[&<>"]/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;'}[c]));}
function ext(n){return (n.split('.').pop()||'').toLowerCase();}
function downloadBlob(blob,name){const u=URL.createObjectURL(blob),a=document.createElement('a');a.href=u;a.download=name;document.body.appendChild(a);a.click();a.remove();setTimeout(()=>URL.revokeObjectURL(u),2000);}
function setStatus(msg,ok=true){const e=$('udsStatus');if(e){e.textContent=msg;e.className='uds-status '+(ok?'ok':'warn');}}
function prettyBytes(n){if(n<1024)return n+' B';if(n<1048576)return (n/1024).toFixed(1)+' KB';return (n/1048576).toFixed(2)+' MB';}
function guessKind(name,text){
 const e=ext(name),t=(text||'').trim();
 if(['geojson','geojsonl'].includes(e)||/^\s*[{[]/.test(t)&&/"(type|features|geometry)"\s*:/.test(t))return 'geo';
 if(['gpx'].includes(e)||/<gpx[\s>]/i.test(t))return 'geo';
 if(['kml'].includes(e)||/<kml[\s>]/i.test(t))return 'geo';
 if(['csv','tsv','ndjson','jsonl'].includes(e))return e==='csv'||e==='tsv'?'table':'records';
 if(['json','xml','yaml','yml'].includes(e))return e==='json'?'records':'structured';
 if(['wav','mp3','ogg','flac','m4a','aac','webm'].includes(e))return 'audio';
 if(['bin','dat','raw','hex','base64'].includes(e))return 'binary';
 if(['fits','fit','nc','h5','hdf','cdf','grib','grib2'].includes(e))return 'scientific-binary';
 if(['txt','log','sql'].includes(e))return 'text';
 if(/^data:audio\//.test(t))return 'audio';
 return 'unknown';
}
function parseCSV(text,sep=','){
 const source=String(text||'').replace(/^\uFEFF/,'').replace(/\r\n?/g,'\n');
 if(!source.trim())return [];
 const out=[];let row=[],cur='',q=false;
 for(let i=0;i<source.length;i++){const c=source[i];if(c==='"'){if(q&&source[i+1]==='"'){cur+='"';i++;}else q=!q;}else if(c===sep&&!q){row.push(cur);cur='';}else if(c==='\n'&&!q){row.push(cur);out.push(row);row=[];cur='';}else cur+=c;}
 if(cur||row.length){row.push(cur);out.push(row);}
 for(let i=out.length-1;i>=0;i--)if(out[i].every(x=>!String(x).trim()))out.splice(i,1);
 if(!out.length)return [];
 const head=out.shift().map(x=>x.trim());return out.map(r=>Object.fromEntries(head.map((h,i)=>[h,r[i]??''])));
}
function normalize(obj){
 let rows=[];
 if(Array.isArray(obj)) rows=obj;
 else if(obj&&Array.isArray(obj.data)) rows=obj.data;
 else if(obj&&Array.isArray(obj.results)) rows=obj.results;
 else if(obj&&Array.isArray(obj.routes)){
   const route=obj.routes[0];
   if(route&&route.geometry&&route.geometry.type==='LineString'&&Array.isArray(route.geometry.coordinates)){
     rows=route.geometry.coordinates.map((p,i)=>({lon:Number(p[0]),lat:Number(p[1]),_route_index:i,_route_distance:route.distance,_route_duration:route.duration}));
   }
 }
 else if(obj&&Array.isArray(obj.features)) return obj.features.map((f,i)=>({id:i,...(f.properties||{}),...((f.geometry&&f.geometry.type==='Point')?{lon:f.geometry.coordinates[0],lat:f.geometry.coordinates[1]}:{geometry:f.geometry})}));
 else if(obj&&obj.hourly&&Array.isArray(obj.hourly.time)){ const h=obj.hourly,n=h.time.length; rows=Array.from({length:n},(_,i)=>Object.fromEntries(Object.entries(h).map(([k,v])=>[k,Array.isArray(v)?v[i]:v]))); }
 else if(obj&&obj.daily&&Array.isArray(obj.daily.time)){ const d=obj.daily,n=d.time.length; rows=Array.from({length:n},(_,i)=>Object.fromEntries(Object.entries(d).map(([k,v])=>[k,Array.isArray(v)?v[i]:v]))); }
 else if(obj&&obj.current&&typeof obj.current==='object') rows=[{...obj.current,_latitude:obj.latitude,_longitude:obj.longitude,_timezone:obj.timezone}];
 else if(obj&&typeof obj==='object') rows=[obj];
 const coord=v=>v==null||String(v).trim()===''?NaN:Number(v);
 return rows.map((r,i)=>{const o={...r,_index:i};const lat=coord(o.lat??o.latitude??o.y??o.LATITUDE??o.Latitude??o._latitude);const lon=coord(o.lon??o.lng??o.longitude??o.x??o.LONGITUDE??o.Longitude??o._longitude);if(Number.isFinite(lat)&&Number.isFinite(lon)){o.lat=lat;o.lon=lon;o._geo=true;}return o;});
}
/* CSV/TSV rows keep their own columns; a lat/latitude + lon/lng/longitude pair also makes them mappable. */
function tableRows(rows){
 const coord=v=>v==null||String(v).trim()===''?NaN:Number(v);
 const pick=(o,names)=>Object.keys(o).find(k=>names.includes(k.trim().toLowerCase()))||null;
 return rows.map((r,i)=>{const o={...r,_index:i};const lk=pick(o,['lat','latitude']),gk=pick(o,['lon','lng','long','longitude']);
  if(lk&&gk){const lat=coord(o[lk]),lon=coord(o[gk]);if(Number.isFinite(lat)&&Number.isFinite(lon)&&Math.abs(lat)<=90&&Math.abs(lon)<=180){
   Object.defineProperty(o,'lat',{value:lat,writable:true,configurable:true,enumerable:lk==='lat'});
   Object.defineProperty(o,'lon',{value:lon,writable:true,configurable:true,enumerable:gk==='lon'});o._geo=true;}}
  return o;});
}
function minMaxBy(items,getValue){let min=Infinity,max=-Infinity;for(const item of items){const n=Number(getValue(item));if(!Number.isFinite(n))continue;if(n<min)min=n;if(n>max)max=n;}return {min,max};}
function numericFields(rows){if(!rows.length)return[];return [...new Set(rows.flatMap(r=>Object.entries(r).filter(([k,v])=>k[0]!=='_'&&v!==''&&Number.isFinite(Number(v))).map(([k])=>k)))].slice(0,40);}
function parseGPX(text){const pts=[];const re=/<trkpt[^>]*lat="([^"]+)"[^>]*lon="([^"]+)"[^>]*>([\s\S]*?)<\/trkpt>/gi;let m,i=0;while((m=re.exec(text))){const s=m[3];const tm=(s.match(/<time>([^<]+)/i)||[])[1];const ele=(s.match(/<ele>([^<]+)/i)||[])[1];pts.push({lat:+m[1],lon:+m[2],time:tm||'',elevation:ele?+ele:null,_index:i++});}return pts;}
function parseKML(text){const pts=[];const re=/<Placemark[\s\S]*?<coordinates>([^<]+)<\/coordinates>[\s\S]*?<\/Placemark>/gi;let m,i=0;while((m=re.exec(text))){const parts=m[1].trim().split(/\s+/);parts.forEach(p=>{const a=p.split(',');if(a.length>=2)pts.push({lon:+a[0],lat:+a[1],elevation:a[2]?+a[2]:null,_index:i++});});}return pts;}
function parseStructured(name,text){
 if(ext(name)==='xml'){const d=new DOMParser().parseFromString(text,'application/xml');if(d.querySelector('parsererror'))throw new Error('XML parse failed: the file is not well-formed.');const kids=[...d.documentElement.children];
   return normalize(kids.length?kids.map(n=>{const o={};[...n.attributes].forEach(a=>o['@'+a.name]=a.value);[...n.children].forEach(c=>{o[c.tagName]=c.children.length?c.textContent.trim().replace(/\s+/g,' '):c.textContent;});if(!n.children.length&&!n.attributes.length)o.value=n.textContent;return o;}):[{value:d.documentElement.textContent}]);}
 if(!window.jsyaml)throw new Error('The YAML engine did not load. Check your connection and reload.');
 return normalize(window.jsyaml.load(text));
}
function parseInput(name,text,buf){
 const k=guessKind(name,text);if(k!=='audio')state.audio=null;state.kind=k;
 if(k==='table')state.records=tableRows(parseCSV(text,ext(name)==='tsv'?'\t':','));
 else if(k==='records'){try{const j=ext(name)==='ndjson'||ext(name)==='jsonl'?text.split(/\r?\n/).filter(Boolean).map(x=>JSON.parse(x)):JSON.parse(text);state.records=normalize(j);}catch(e){state.records=[];throw new Error('JSON/NDJSON parse failed: '+e.message);}}
 else if(k==='geo'){if(ext(name)==='gpx')state.records=parseGPX(text);else if(ext(name)==='kml')state.records=parseKML(text);else state.records=normalize(JSON.parse(text));}
 else if(k==='structured'){state.records=parseStructured(name,text);}
 else if(k==='text'){state.records=text.split(/\r?\n/).filter(Boolean).map((line,i)=>({_index:i,line}));}
 else if(k==='binary'||k==='scientific-binary'){state.records=[];}
 else if(k==='audio'){state.audio=buf;state.records=[];}
 else {try{state.records=normalize(JSON.parse(text));state.kind='records';}catch{state.records=text.split(/\r?\n/).filter(Boolean).map((line,i)=>({_index:i,line}));state.kind='text';}}
 state.raw=text;state.sourceName=name;state.meta={bytes:buf?.byteLength||text.length,kind:state.kind,rows:state.records.length,numeric:numericFields(state.records)};
 renderPreview();updateControls();
 setStatus(state.records.length?'Loaded '+name+' ('+state.records.length+' rows)':state.audio?'Loaded '+name+' (audio)':'Loaded '+name+', but no rows were found.',!!(state.records.length||state.audio));
}
async function loadFile(f){state.audioPeaks=null;const buf=await f.arrayBuffer();let text='';if(!['audio','binary','scientific-binary'].includes(guessKind(f.name,''))){text=new TextDecoder().decode(buf);}else if(['txt','csv','json','geojson','gpx','kml','ndjson','jsonl','tsv'].includes(ext(f.name))){text=new TextDecoder().decode(buf);}parseInput(f.name,text,buf);}
function renderPreview(){
 const meta=$('udsMeta');if(meta)meta.innerHTML='<div class="uds-pill"><b>'+esc(state.kind.toUpperCase())+'</b><span>'+prettyBytes(state.meta.bytes||0)+'</span></div><div class="uds-pill"><b>'+state.records.length+'</b><span>normalized rows</span></div><div class="uds-pill"><b>'+state.meta.numeric.length+'</b><span>numeric fields</span></div>';
 const p=$('udsPreview');if(!p)return;
 if(state.audio){if(audioPreviewBuffer!==state.audio){if(audioPreviewUrl)URL.revokeObjectURL(audioPreviewUrl);audioPreviewUrl=URL.createObjectURL(new Blob([state.audio]));audioPreviewBuffer=state.audio;}p.innerHTML='<audio controls src="'+audioPreviewUrl+'"></audio>';return;}if(audioPreviewUrl){URL.revokeObjectURL(audioPreviewUrl);audioPreviewUrl=null;audioPreviewBuffer=null;}
 const rows=state.records.slice(0,8);if(!rows.length){p.innerHTML=['binary','scientific-binary','unknown'].includes(state.kind)?'<div class="uds-empty">Binary/scientific or unsupported-native data loaded. Use the conversion/export layer or Local Engine for native decoding.</div>':'<div class="uds-empty">No rows were found in this file.</div>';return;}
 const keys=[...new Set(rows.flatMap(r=>Object.keys(r)))].filter(k=>k!=='_index'&&k!=='_geo').slice(0,8);
 p.innerHTML='<div class="uds-table-wrap"><table><thead><tr>'+keys.map(k=>'<th>'+esc(k)+'</th>').join('')+'</tr></thead><tbody>'+rows.map(r=>'<tr>'+keys.map(k=>'<td>'+esc(typeof r[k]==='object'?JSON.stringify(r[k]):r[k])+'</td>').join('')+'</tr>').join('')+'</tbody></table></div>';
}
function updateControls(){
 const nums=numericFields(state.records),sel=$('udsField');if(sel)sel.innerHTML=nums.map(x=>'<option>'+esc(x)+'</option>').join('')||'<option value="">Auto</option>';
 const type=$('udsVizType');if(type)type.value=state.records.some(r=>r._geo)?'map':state.audio?'audio':'chart';
}
function rowsForExport(){
 return state.records.map(r=>{const o={};for(const [k,v] of Object.entries(r)){if(k!=='_index'&&k!=='_geo')o[k]=v;}return o;});
}
function geoJSON(){
 const features=state.records.filter(r=>(Number.isFinite(r.lat)&&Number.isFinite(r.lon))||(r.geometry&&typeof r.geometry==='object'&&r.geometry.type)).map(r=>{const point=Number.isFinite(r.lat)&&Number.isFinite(r.lon);return {type:'Feature',geometry:point?{type:'Point',coordinates:[r.lon,r.lat]}:r.geometry,properties:Object.fromEntries(Object.entries(r).filter(([k])=>!['_index','_geo','lat','lon','geometry'].includes(k)))};});
 return {type:'FeatureCollection',features};
}
function csvOut(rows){
 if(window.OMNI_SECURITY)return window.OMNI_SECURITY.safeCsv(rows,',',true);
 const keys=[...new Set(rows.flatMap(r=>Object.keys(r)))];const q=v=>{let s=v==null?'':typeof v==='object'?JSON.stringify(v):String(v);if(/^[\x00-\x20]*[=+@-]/.test(s)||/^[\t\r\n]/.test(s))s="'"+s;return '"'+s.replace(/"/g,'""')+'"';};return [keys.map(q).join(','),...rows.map(r=>keys.map(k=>q(r[k])).join(','))].join('\r\n');
}
function draw(){
 const c=$('udsCanvas');if(!c)return;
 const dpr=devicePixelRatio||1,w=c.clientWidth||800,h=380;
 c.width=w*dpr;c.height=h*dpr;
 const x=c.getContext('2d');x.setTransform(dpr,0,0,dpr,0,0);x.clearRect(0,0,w,h);
 x.fillStyle='#f7f9ff';x.fillRect(0,0,w,h);

 const rows=state.records,field=$('udsField')?.value||numericFields(rows)[0];
 const chartLeft=76,chartRight=24,chartTop=44,chartBottom=58;
 const plotW=Math.max(1,w-chartLeft-chartRight),plotH=Math.max(1,h-chartTop-chartBottom);
 const fmtNum=v=>{const n=Number(v);if(!Number.isFinite(n))return '';return Math.abs(n)>=1000?n.toLocaleString(undefined,{maximumFractionDigits:0}):n.toLocaleString(undefined,{maximumFractionDigits:2});};
 const niceField=v=>String(v||'').replace(/_/g,' ').replace(/\b\w/g,m=>m.toUpperCase());
 const unitForField=k=>{
   const s=String(k||'').toLowerCase();
   if(/temperature|temp/.test(s))return '°C';
   if(/relative[_ ]?humidity|humidity/.test(s))return '%';
   if(/precip|rain/.test(s))return 'mm';
   if(/wind[_ ]?speed/.test(s))return 'km/h';
   if(/pressure|press/.test(s))return 'hPa';
   if(/elevation|altitude/.test(s))return 'm';
   if(/latitude|^lat$|longitude|^lon$|^lng$/.test(s))return '°';
   return '';
 };
 const fieldTitle=niceField(field)+(unitForField(field)?' ('+unitForField(field)+')':'');
 const findXField=()=>{
   const candidates=['time','datetime','date','timestamp','created_at','recorded_at','_time'];
   const keys=rows.length?Object.keys(rows[0]):[];
   return candidates.find(k=>keys.includes(k))||keys.find(k=>/time|date/i.test(k));
 };
 const xField=findXField();
 const xTitle=xField?niceField(xField):'Record / Index';
 const formatX=v=>{
   if(v==null)return '';
   const d=new Date(v);
   if(xField&&Number.isFinite(d.getTime())){
     if(/date/i.test(xField)&&!String(v).includes('T'))return d.toLocaleDateString(undefined,{month:'short',day:'numeric'});
     return d.toLocaleString(undefined,{month:'short',day:'numeric',hour:'2-digit',minute:'2-digit'});
   }
   return String(v);
 };

 if(state.audio){drawWave(x,w,h);return;}

 const pts=rows.filter(r=>Number.isFinite(r.lat)&&Number.isFinite(r.lon));
 if($('udsVizType')?.value==='map'||pts.length){
   if(!pts.length){x.fillStyle='#65718a';x.font='16px sans-serif';x.fillText('No latitude/longitude coordinates available for this map',24,40);return;}
   const bx=minMaxBy(pts,r=>r.lon),by=minMaxBy(pts,r=>r.lat),minx=bx.min,maxx=bx.max,miny=by.min,maxy=by.max;
   const sx=Math.max(maxx-minx,1e-9),sy=Math.max(maxy-miny,1e-9);
   x.strokeStyle='#dce3ef';x.lineWidth=1;
   for(let i=1;i<8;i++){const px=chartLeft+i*plotW/8,py=chartTop+i*plotH/8;x.beginPath();x.moveTo(px,chartTop);x.lineTo(px,chartTop+plotH);x.stroke();x.beginPath();x.moveTo(chartLeft,py);x.lineTo(chartLeft+plotW,py);x.stroke();}
   x.strokeStyle='#7c879d';x.beginPath();x.moveTo(chartLeft,chartTop);x.lineTo(chartLeft,chartTop+plotH);x.lineTo(chartLeft+plotW,chartTop+plotH);x.stroke();
   x.fillStyle='#65718a';x.font='12px system-ui,sans-serif';x.textAlign='center';
   for(let i=0;i<5;i++){const v=minx+(maxx-minx)*i/4,px=chartLeft+plotW*i/4;x.fillText(fmtNum(v),px,chartTop+plotH+20);}
   x.textAlign='right';for(let i=0;i<5;i++){const v=miny+(maxy-miny)*i/4,py=chartTop+plotH-plotH*i/4;x.fillText(fmtNum(v),chartLeft-10,py+4);}
   x.textAlign='center';x.font='600 13px system-ui,sans-serif';x.fillText('X: Longitude (°)',chartLeft+plotW/2,h-12);
   x.save();x.translate(18,chartTop+plotH/2);x.rotate(-Math.PI/2);x.fillText('Y: Latitude (°)',0,0);x.restore();
   pts.slice(0,10000).forEach(r=>{const px=chartLeft+(r.lon-minx)/sx*plotW,py=chartTop+plotH-(r.lat-miny)/sy*plotH;x.beginPath();x.arc(px,py,4,0,Math.PI*2);x.fillStyle='#635bff';x.fill();});
   x.fillStyle='#182033';x.font='600 14px system-ui,sans-serif';x.textAlign='left';x.fillText('Coordinate map',chartLeft,20);
   return;
 }

 const vals=rows.map(r=>Number(r[field]));
 const pairs=rows.map((r,i)=>({r,v:vals[i]})).filter(p=>Number.isFinite(p.v));
 if(!pairs.length){
   x.fillStyle='#65718a';x.font='16px sans-serif';x.fillText('No numeric field available for visualization',24,40);return;
 }
 const visible=pairs.slice(0,5000),vlist=visible.map(p=>p.v);
 const bounds=minMaxBy(vlist,v=>v),min=bounds.min,max=bounds.max,span=max-min||1;
 x.strokeStyle='#dce3ef';x.lineWidth=1;
 for(let i=0;i<6;i++){const py=chartTop+plotH*i/5;x.beginPath();x.moveTo(chartLeft,py);x.lineTo(chartLeft+plotW,py);x.stroke();}
 x.strokeStyle='#7c879d';x.beginPath();x.moveTo(chartLeft,chartTop);x.lineTo(chartLeft,chartTop+plotH);x.lineTo(chartLeft+plotW,chartTop+plotH);x.stroke();

 x.fillStyle='#65718a';x.font='12px system-ui,sans-serif';x.textAlign='right';
 for(let i=0;i<6;i++){const v=max-span*i/5,py=chartTop+plotH*i/5;x.fillText(fmtNum(v),chartLeft-10,py+4);}
 x.textAlign='center';
 const xCount=Math.min(5,visible.length);
 for(let i=0;i<xCount;i++){
   const idx=xCount===1?0:Math.round(i*(visible.length-1)/(xCount-1));
   const px=chartLeft+idx/(Math.max(1,visible.length-1))*plotW;
   x.fillText(formatX(visible[idx].r[xField]),px,chartTop+plotH+20);
 }
 x.font='600 13px system-ui,sans-serif';
 x.fillText('X: '+xTitle,chartLeft+plotW/2,h-12);
 x.save();x.translate(18,chartTop+plotH/2);x.rotate(-Math.PI/2);x.fillText('Y: '+fieldTitle,0,0);x.restore();

 x.strokeStyle='#635bff';x.lineWidth=2;x.beginPath();
 visible.forEach((p,i)=>{const px=chartLeft+i/(Math.max(1,visible.length-1))*plotW,py=chartTop+plotH-(p.v-min)/span*plotH;i?x.lineTo(px,py):x.moveTo(px,py);});
 x.stroke();x.lineWidth=1;

 x.fillStyle='#182033';x.textAlign='left';x.font='600 14px system-ui,sans-serif';
 x.fillText('Y: '+fieldTitle,chartLeft,20);
 if(xField){x.fillStyle='#65718a';x.font='12px system-ui,sans-serif';x.fillText('X values from '+niceField(xField),chartLeft+190,20);}
}
async function decodePeaks(){
 if(state.audioPeaks||!state.audio)return state.audioPeaks;const Ctx=window.AudioContext||window.webkitAudioContext;if(!Ctx)return null;
 const ctx=new Ctx();try{const b=await ctx.decodeAudioData(state.audio.slice(0));const d=b.getChannelData(0),n=2000,step=Math.max(1,Math.floor(d.length/n)),peaks=new Float32Array(n*2);
   for(let i=0;i<n;i++){let lo=1,hi=-1;for(let j=i*step,e=Math.min(d.length,j+step);j<e;j+=Math.max(1,step>>6)){const v=d[j];if(v<lo)lo=v;if(v>hi)hi=v;}peaks[i*2]=lo>hi?0:lo;peaks[i*2+1]=lo>hi?0:hi;}
   state.audioPeaks=peaks;return peaks;}catch(_){return null;}finally{try{ctx.close();}catch(_){}}
}
function drawWave(x,w,h){const u=state.audio;if(!u)return;
 if(state.audioPeaks){const p=state.audioPeaks,n=p.length/2;x.strokeStyle='#ec4899';x.beginPath();for(let i=0;i<w;i++){const k=Math.floor(i/w*n);x.moveTo(i+.5,h/2-p[k*2+1]*h*.42);x.lineTo(i+.5,h/2-p[k*2]*h*.42);}x.stroke();return;}
 decodePeaks().then(p=>{if(p)draw();});const a=new Uint8Array(u);let step=Math.max(1,Math.floor(a.length/(w*2)));x.strokeStyle='#ec4899';x.beginPath();for(let i=0;i<w;i++){let lo=255,hi=0;for(let j=0;j<step&&i*step+j<a.length;j++){const v=a[i*step+j];lo=Math.min(lo,v);hi=Math.max(hi,v);}const y1=h/2+(lo-128)/128*(h*.42),y2=h/2+(hi-128)/128*(h*.42);x.moveTo(i,y1);x.lineTo(i,y2);}x.stroke();}
function sonify(duration=8){
 const vals=state.records.map(r=>Number(r[$('udsField')?.value])).filter(Number.isFinite);if(!vals.length)throw new Error('Select a numeric field first.');
 const sr=44100,n=sr*duration,buf=new ArrayBuffer(44+n*2),dv=new DataView(buf);function w(o,s){for(let i=0;i<s.length;i++)dv.setUint8(o+i,s.charCodeAt(i));}w(0,'RIFF');dv.setUint32(4,36+n*2,true);w(8,'WAVE');w(12,'fmt ');dv.setUint32(16,16,true);dv.setUint16(20,1,true);dv.setUint16(22,1,true);dv.setUint32(24,sr,true);dv.setUint32(28,sr*2,true);dv.setUint16(32,2,true);dv.setUint16(34,16,true);w(36,'data');dv.setUint32(40,n*2,true);
 const bounds=minMaxBy(vals,v=>v),mn=bounds.min,mx=bounds.max,sp=mx-mn||1;for(let i=0;i<n;i++){const p=i/(n-1),idx=Math.floor(p*(vals.length-1)),v=(vals[idx]-mn)/sp;const freq=140+v*900,env=.22+.5*Math.min(1,4*Math.min(p,1-p));const s=Math.sin(2*Math.PI*freq*i/sr)*env;dv.setInt16(44+i*2,Math.max(-1,Math.min(1,s))*32767,true);}return new Blob([buf],{type:'audio/wav'});
}
function htmlReport(){
 const g=state.records.some(r=>Number.isFinite(r.lat)&&Number.isFinite(r.lon));return '<!doctype html><meta charset="utf-8"><title>Omni Data Report</title><style>body{font-family:system-ui;margin:30px;background:#f5f7fb;color:#182033}table{border-collapse:collapse;width:100%}td,th{padding:7px;border:1px solid #dce3ef;text-align:left}</style><h1>Omni Universal Data Report</h1><p>Source: '+esc(state.sourceName)+' · Type: '+esc(state.kind)+' · Rows: '+state.records.length+'</p><pre>'+esc(JSON.stringify({meta:state.meta,geojson:g?geoJSON():null},null,2))+'</pre>';
}
async function exportVideo(){
 const c=$('udsCanvas');if(!c)throw new Error('Visualization canvas unavailable.');
 const fps=24,seconds=Math.max(2,Math.min(20,Number($('udsVideoDuration')?.value||8)));
 const stream=c.captureStream(fps);const chunks=[];
 const mime=['video/webm;codecs=vp9','video/webm;codecs=vp8','video/webm','video/mp4'].find(t=>window.MediaRecorder&&MediaRecorder.isTypeSupported&&MediaRecorder.isTypeSupported(t));
 if(!window.MediaRecorder||!mime)throw new Error('Video recording is not supported in this browser — export PNG instead.');
 const rec=new MediaRecorder(stream,{mimeType:mime});
 rec.ondataavailable=e=>{if(e.data.size)chunks.push(e.data)};
 const done=new Promise((resolve,reject)=>{rec.onstop=resolve;rec.onerror=reject});
 rec.start();
 const start=performance.now();
 function frame(t){const p=Math.min(1,(t-start)/(seconds*1000));draw();if(state.records.length){const old=state.records;const n=Math.max(1,Math.floor(p*old.length));state.records=old.slice(0,n);draw();state.records=old;}if(p<1)requestAnimationFrame(frame);else rec.stop();}
 requestAnimationFrame(frame);await done;const vext=mime.startsWith('video/mp4')?'mp4':'webm';downloadBlob(new Blob(chunks,{type:mime.split(';')[0]}),stem()+'-visualization.'+vext);
}
function stem(){return (state.sourceName||'omni-data').replace(/\.[^.]+$/,'').replace(/[\\/:*?"<>|]+/g,'_')||'omni-data';}
async function exportAs(fmt){
 if(['json','csv','txt','geojson','html'].includes(fmt)&&!state.records.length)throw new Error(state.sourceName?'No records were found in '+state.sourceName+', so there is nothing to export.':'Load a file or URL first.');
 if(fmt==='geojson'&&!geoJSON().features.length)throw new Error('GeoJSON needs latitude/longitude columns or GeoJSON geometry.');
 if(fmt==='json'){downloadBlob(new Blob([JSON.stringify(rowsForExport(),null,2)],{type:'application/json'}),state.sourceName.replace(/\.[^.]+$/,'')+'.json');}
 else if(fmt==='csv'){downloadBlob(new Blob([csvOut(rowsForExport())],{type:'text/csv'}),state.sourceName.replace(/\.[^.]+$/,'')+'.csv');}
 else if(fmt==='geojson'){downloadBlob(new Blob([JSON.stringify(geoJSON(),null,2)],{type:'application/geo+json'}),state.sourceName.replace(/\.[^.]+$/,'')+'.geojson');}
 else if(fmt==='svg'){const pts=state.records.filter(r=>Number.isFinite(r.lat)&&Number.isFinite(r.lon));if(!pts.length)throw new Error('SVG map requires latitude/longitude records.');const bx=minMaxBy(pts,r=>r.lon),by=minMaxBy(pts,r=>r.lat),minx=bx.min,maxx=bx.max,miny=by.min,maxy=by.max,sx=maxx-minx||1,sy=maxy-miny||1;const circles=pts.map(r=>'<circle cx="'+(20+(r.lon-minx)/sx*760).toFixed(1)+'" cy="'+(380-(r.lat-miny)/sy*340).toFixed(1)+'" r="3"/>').join('');downloadBlob(new Blob(['<svg xmlns="http://www.w3.org/2000/svg" width="800" height="400"><rect width="100%" height="100%" fill="#f7f9ff"/><g fill="#635bff">'+circles+'</g></svg>'],{type:'image/svg+xml'}),stem()+'-map.svg');}
 else if(fmt==='png'){draw();const c=$('udsCanvas');const b=await new Promise(r=>c.toBlob(r,'image/png'));downloadBlob(b,stem()+'-visualization.png');}
 else if(fmt==='wav'){downloadBlob(sonify(Number($('udsDuration')?.value||8)),stem()+'-sonification.wav');}
 else if(fmt==='webm'){await exportVideo();}
 else if(fmt==='html'){downloadBlob(new Blob([htmlReport()],{type:'text/html'}),stem()+'-report.html');}
 else if(fmt==='txt'){downloadBlob(new Blob([rowsForExport().map(r=>Object.entries(r).map(([k,v])=>k+'='+(v&&typeof v==='object'?JSON.stringify(v):v)).join(' | ')).join('\n')],{type:'text/plain'}),stem()+'.txt');}
}
async function fetchURL(){
 const u=$('udsUrl')?.value.trim();if(!u)throw new Error('Enter a public URL/API endpoint.');setStatus('Fetching…');const r=await fetch(u,{mode:'cors'});if(!r.ok)throw new Error('HTTP '+r.status+' — the source may not permit browser CORS.');const ct=r.headers.get('content-type')||'';const buf=await r.arrayBuffer();const name=(u.split('/').pop()||'remote-data').split('?')[0]||'remote-data';const text=/json|text|csv|xml|geo\+json|gpx|kml/i.test(ct)?new TextDecoder().decode(buf):'';if(/audio\//i.test(ct))state.audio=buf;parseInput(name,text,buf);setStatus('Fetched '+name);}
function bytesToBinaryString(bytes){let out='';const chunkSize=0x4000;for(let start=0;start<bytes.length;start+=chunkSize)out+=String.fromCharCode(...bytes.subarray(start,Math.min(start+chunkSize,bytes.length)));return out;}
function encodedConvert(){
 const input=$('udsEncodedInput')?.value.trim();if(!input)throw new Error('Enter encoded data first.');
 const mode=$('udsEncodedMode')?.value||'hex-to-base64';
 let bytes;
 if(mode==='hex-to-base64'||mode==='hex-to-text'){const clean=input.replace(/0x/gi,'').replace(/[^0-9a-f]/gi,'');if(clean.length%2)throw new Error('Hex input must contain complete byte pairs.');bytes=new Uint8Array(clean.length/2);for(let i=0;i<bytes.length;i++)bytes[i]=parseInt(clean.slice(i*2,i*2+2),16);}
 else if(mode==='base64-to-hex'||mode==='base64-to-text'){const bin=atob(input.replace(/\s/g,''));bytes=Uint8Array.from(bin,c=>c.charCodeAt(0));}
 else if(mode==='text-to-hex'){bytes=new TextEncoder().encode(input);}
 else if(mode==='text-to-base64'){bytes=new TextEncoder().encode(input);}
 else throw new Error('Unsupported encoding mode.');
 let out='';
 if(mode==='hex-to-base64'||mode==='text-to-base64')out=btoa(bytesToBinaryString(bytes));
 else if(mode==='hex-to-text'||mode==='base64-to-text')out=new TextDecoder().decode(bytes);
 else if(mode==='base64-to-hex'||mode==='text-to-hex')out=[...bytes].map(b=>b.toString(16).padStart(2,'0')).join(' ');
 $('udsEncodedOutput').value=out;
 const blob=new Blob([out],{type:'text/plain'});$('udsEncodedDownload').onclick=()=>downloadBlob(blob,'omni-encoded-conversion.txt');
}
function resetStudio(){
 Object.assign(state,{raw:null,sourceName:'',kind:'unknown',records:[],meta:{bytes:0,kind:'unknown',rows:0,numeric:[]},audio:null,audioPeaks:null,animation:null,file:null});
 if(audioPreviewUrl){URL.revokeObjectURL(audioPreviewUrl);audioPreviewUrl=null;audioPreviewBuffer=null;}
 const i=$('udsInput');if(i)i.value='';['udsMeta','udsPreview'].forEach(id=>{const e=$(id);if(e)e.innerHTML='';});
 const sel=$('udsField');if(sel)sel.innerHTML='<option value="">Auto</option>';
 const c=$('udsCanvas');if(c){const x=c.getContext('2d');x.setTransform(1,0,0,1,0,0);x.clearRect(0,0,c.width,c.height);}
 setStatus('Ready — load a file or fetch a URL.');
}
function bind(){
 if(__udsBound)return;
 const d=$('udsDrop'),i=$('udsInput');if(!d||!i){console.warn('[OMNI Universal Data] controls not found');return;}
 __udsBound=true;
 const set=f=>f&&loadFile(f).catch(e=>setStatus(e.message,false));
 i.addEventListener('change',e=>set(e.target.files[0]));d.addEventListener('click',e=>{if(e.target!==i)i.click()});d.addEventListener('dragover',e=>{e.preventDefault();d.classList.add('dragover')});d.addEventListener('dragleave',()=>d.classList.remove('dragover'));d.addEventListener('drop',e=>{e.preventDefault();d.classList.remove('dragover');set(e.dataTransfer.files[0])});
 $('udsFetch')?.addEventListener('click',()=>fetchURL().catch(e=>setStatus(e.message,false)));
 $('udsVisualize')?.addEventListener('click',()=>{draw();setStatus('Visualization rendered');});
 $('udsExport')?.addEventListener('click',()=>exportAs($('udsFormat').value).catch(e=>setStatus(e.message,false)));
 $('udsSonify')?.addEventListener('click',()=>{try{downloadBlob(sonify(Number($('udsDuration').value||8)),stem()+'-sonification.wav');setStatus('Sonification generated');}catch(e){setStatus(e.message,false)}});
 $('udsReset')?.addEventListener('click',resetStudio);
 $('udsPreset')?.addEventListener('change',e=>{const v=e.target.value;if(v)$('udsUrl').value=v;});
 $('udsEncodedRun')?.addEventListener('click',()=>{try{encodedConvert();setStatus('Encoded data converted.')}catch(e){setStatus(e.message,false)}});
 window.addEventListener('resize',()=>{if(state.records.length||state.audio)draw();});
}
try{
  if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',bind,{once:true});else bind();
  window.OMNI_UNIVERSAL_DATA={state,exportAs,sonify,fetchURL,loadFile};
}catch(e){console.error('[OMNI Universal Data] init failed',e);const s=$('udsStatus');if(s){s.textContent='Universal Data engine failed to initialize: '+e.message;s.className='uds-status warn';}}
})();
