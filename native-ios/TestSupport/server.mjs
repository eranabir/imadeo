import http from 'node:http';
import {readFileSync,writeFileSync} from 'node:fs';
const image=readFileSync(new URL('../../mobile/assets/icon.png',import.meta.url));
const landscape=readFileSync(new URL('./landscape.png',import.meta.url)), portrait=readFileSync(new URL('./portrait.png',import.meta.url));
const video=readFileSync(new URL('./video.mp4',import.meta.url));
const events=[], uploaded=new Set(), excluded=new Set();
let favorite=false, vault=false, failUpload=false, videoMode=false;
const asset=n=>({id:'native-'+n,ownerId:'native-user',type:videoMode&&n===1?'VIDEO':'IMAGE',originalFileName:videoMode&&n===1?'Native video.mp4':'Native photo '+n+'.png',localDateTime:'2026-12-01T10:00:00Z',isFavorite:favorite,rotation:0,visibility:'TIMELINE',faces:[{id:'face-'+n}]});
const folder={id:'folder-a',name:'Native folder',isLocked:false,assetCount:2};const secondFolder={id:'folder-b',name:'A longer folder title that wraps onto two lines',isLocked:false,assetCount:2};const album={id:'album-a',albumName:'Native album',assetCount:2,coverAssetId:'native-0'};const secondAlbum={id:'album-b',albumName:'A longer album title for the uniform card check',assetCount:2,coverAssetId:'native-1'};
const subject={id:'subject-a',name:'Native person',kind:'PERSON',faceCount:2};
const token='header.'+Buffer.from(JSON.stringify({sub:'native-user',exp:Math.floor(Date.now()/1000)+36000})).toString('base64url')+'.signature';
const server=http.createServer(async(req,res)=>{
 const url=new URL(req.url,'http://127.0.0.1'),chunks=[];for await(const chunk of req)chunks.push(chunk);const bytes=Buffer.concat(chunks);
 const event={method:req.method,path:url.pathname,query:Object.fromEntries(url.searchParams),authorization:!!req.headers.authorization,cookie:!!req.headers.cookie};
 if((req.headers['content-type']??'').includes('application/json')){try{event.body=JSON.parse(bytes)}catch{}}
 events.push(event);writeFileSync('/tmp/imadeo-full-native-network.json',JSON.stringify(events,null,2));
 const json=(value,status=200)=>{res.writeHead(status,{'Content-Type':'application/json'});res.end(JSON.stringify(value))};
 if(url.pathname==='/__events')return json(events);
 if(url.pathname==='/__reset'){uploaded.clear();excluded.clear();favorite=false;vault=false;failUpload=false;videoMode=false;return json({ok:true})}
 if(url.pathname==='/__favorite'){favorite=true;return json({ok:true})}
 if(url.pathname==='/__video'){videoMode=true;return json({ok:true})}
 if(url.pathname==='/__uploaded')return json([...uploaded]);
 if(url.pathname==='/__fail-upload'){failUpload=true;return json({ok:true})}
 if(url.pathname==='/api')return json({version:'1.0.1'});
 if(url.pathname==='/api/auth/registration')return json({allowed:true,isFirstUser:false});
 if(url.pathname==='/api/auth/login'){uploaded.clear();excluded.clear();favorite=false;vault=false;failUpload=false;}
 if(['/api/auth/login','/api/auth/sign-up','/api/auth/refresh'].includes(url.pathname))return json({accessToken:token,refreshToken:'native-refresh',user:{id:'native-user',name:'Native tester'}});
 if(url.pathname==='/api/assets/upload'){
  if(failUpload){failUpload=false;return json({message:'Test server is out of storage'},507)}
  const text=bytes.toString('latin1'),get=key=>new RegExp('name="'+key+'"\\r\\n\\r\\n([^\\r]+)').exec(text)?.[1];
  const id=get('deviceAssetId');if(!id||!event.authorization||!text.includes('name="assetData"; filename='))return json({message:'Invalid native multipart upload'},400);
  uploaded.add(id);event.deviceAssetId=id;event.filename=/filename="([^"]+)"/.exec(text)?.[1];writeFileSync('/tmp/imadeo-full-native-network.json',JSON.stringify(events,null,2));return json({id:'uploaded-native'},201);
 }
 if(!event.authorization)return json({message:'Unauthorized'},401);
 if(url.pathname==='/api/users/me/deletion')return json({gracePeriodDays:30,hasPassword:true,requiresSuccessor:false,willEmptyServer:false,leavesServerWithoutAdmin:false,successors:[]});
 if(url.pathname==='/api/users/me/statistics')return json({images:22680,videos:0,total:22680,usageInBytes:'123456789',disk:{availableBytes:1234567890}});
 if(url.pathname==='/api/users/me')return json({id:'native-user',name:'Native tester',email:'native@test.imadeo',quotaUsageInBytes:'123456789',quotaSizeInBytes:null});
 if(url.pathname==='/api/users')return json([{id:'peer-a',name:'Native friend',email:'friend@test.imadeo'}]);
 if(url.pathname==='/api/auth/vault')return json({isConfigured:true,isUnlocked:vault,unlockedUntil:vault?new Date(Date.now()+600000).toISOString():null});
 if(url.pathname==='/api/auth/vault/unlock'){vault=true;return json({isUnlocked:true,unlockedUntil:new Date(Date.now()+600000).toISOString()})}
 if(url.pathname==='/api/auth/vault/lock'){vault=false;return json({successful:true})}
 if(url.pathname.startsWith('/api/assets/native-1/')&&(url.pathname.endsWith('/video')||url.pathname.endsWith('/original')||url.pathname.endsWith('/download'))&&videoMode){
  const range=/^bytes=(\d+)-(\d*)$/.exec(req.headers.range??'');
  const start=range?Number(range[1]):0,end=range&&range[2]?Math.min(Number(range[2]),video.length-1):video.length-1;
  if(start> end||start>=video.length){res.writeHead(416,{'Content-Range':`bytes */${video.length}`});res.end();return}
  res.writeHead(range?206:200,{'Content-Type':'video/mp4','Content-Length':end-start+1,'Accept-Ranges':'bytes',...(range?{'Content-Range':`bytes ${start}-${end}/${video.length}`}:{})});res.end(req.method==='HEAD'?undefined:video.subarray(start,end+1));return
 }
 if(url.pathname.endsWith('/thumbnail')||url.pathname.endsWith('/thumbnail.jpg')||url.pathname.endsWith('/original')||url.pathname.endsWith('/download')){res.writeHead(200,{'Content-Type':'image/png'});res.end(url.pathname.includes('native-0/') ? landscape : url.pathname.includes('native-1/') ? portrait : image);return}
 if(url.pathname==='/api/assets/backed-up')return json([...uploaded]);
 if(url.pathname==='/api/assets/backup-exclusions')return json([...excluded]);
 if(req.method!=='GET'){
  if(event.body?.isFavorite!==undefined)favorite=event.body.isFavorite;
  if(req.method==='POST'&&['/api/folders','/api/albums','/api/people-and-pets'].includes(url.pathname))return json({id:'created-item',...event.body},201);
  return json({successful:true});
 }
 if(url.pathname==='/api/assets/places')return json([
  {city:'Tel Aviv',country:'Israel',count:2,latitude:32.08,longitude:34.78,coverAssetId:'native-0'},
  {city:'Jerusalem',country:'Israel',count:1,latitude:31.77,longitude:35.21,coverAssetId:'native-1'},
 ]);
 if(url.pathname.endsWith('/status'))return json({total:22680,indexed:22680,pending:0,processing:false});
 if(url.pathname==='/api/folders/tree')return json([{...folder,children:[{id:'folder-nested',name:'Nested folder',isLocked:false,assetCount:0,albums:[{id:'album-nested',albumName:'Nested album',assetCount:0}]}]}]);
 if(url.pathname==='/api/folders/root'||url.pathname.endsWith('/contents')){
  const page=Number(url.searchParams.get('page')??1),size=Number(url.searchParams.get('size')??60);return json({folder,folders:url.pathname==='/api/folders/root'?[folder,secondFolder]:[],albums:url.pathname==='/api/folders/root'?[album]:[],assets:Array.from({length:Math.min(size,2)},(_,i)=>asset(i)),pagination:{page,size,total:2,pages:1}})
 }
 if(url.pathname==='/api/albums')return json([album,secondAlbum,{id:'album-nested',albumName:'Nested album',folderId:'folder-nested',assetCount:0}]);
 if(/^\/api\/albums\/album-[ab]$/.test(url.pathname))return json({...album,assets:[asset(0),asset(1)],pagination:{page:1,size:60,total:2}});
 if(url.pathname==='/api/devices')return json([
  {id:'device-a',name:'Native device',assetCount:2,clientId:'different-device',coverAssetId:'native-0'},
  {id:'device-empty',name:'iPhone Duo',assetCount:0,clientId:'empty-device',coverAssetId:null},
  {id:'device-b',name:'iPhone',assetCount:142,clientId:'another-device',coverAssetId:'native-1'},
  {id:'device-c',name:'iPhone',assetCount:1,clientId:'third-device',coverAssetId:'native-2'},
 ]);
 if(url.pathname==='/api/people-and-pets')return json([subject]);
 if((url.pathname==='/api/assets'&&url.searchParams.has('filename'))||url.pathname==='/api/assets/search/context'){
  const text=(url.searchParams.get('filename')??url.searchParams.get('text')??'').toLowerCase();
  const page=Number(url.searchParams.get('page')??1),size=Number(url.searchParams.get('size')??60);
  const matches=Array.from({length:30},(_,i)=>asset(i)).filter(item=>item.originalFileName.toLowerCase().includes(text));
  return json({items:matches.slice((page-1)*size,page*size),pagination:{page,size,total:matches.length,pages:Math.ceil(matches.length/size)}});
 }
 if(url.pathname==='/api/assets'||url.pathname.includes('/search/')||url.pathname.endsWith('/assets')||url.pathname.startsWith('/api/albums/')){
  const page=Number(url.searchParams.get('page')??1),size=Number(url.searchParams.get('size')??60),total=url.searchParams.get('deviceId')==='device-empty'?0:url.searchParams.has('isFavorite')?(favorite?1:0):22680;
  const items=Array.from({length:Math.max(0,Math.min(size,total-(page-1)*size))},(_,i)=>asset((page-1)*size+i));
  return json({items,assets:items,pagination:{page,size,total,pages:Math.ceil(total/size)}})
 }
 if(url.pathname.startsWith('/api/assets/native-'))return json({...asset(Number(url.pathname.split('-').pop())),exifInfo:{exifImageWidth:1024,exifImageHeight:1024,make:'Native fixture'}});
 return json([]);
});server.listen(8894,'127.0.0.1',()=>console.log('Native iOS fixture at http://127.0.0.1:8894'));
