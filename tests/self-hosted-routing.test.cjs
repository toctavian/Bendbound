const assert = require('node:assert/strict');
const { test } = require('node:test');
const fs = require('node:fs');
const path = require('node:path');
const ts = require('typescript');
const source=ts.transpileModule(fs.readFileSync(path.join(__dirname,'../src/utils/routes.ts'),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS}}).outputText;
function load(fetch,env={}){const api={};new Function('exports','fetch','process',source)(api,fetch,{env:{EXPO_PUBLIC_ROUTING_URL:'https://routing.example.test/',...env}});return api;}
const center={latitude:51.5,longitude:-0.12};
const shape='??o}@??o}@n}@??n}@'; // 0,0 -> .001,0 -> .001,.001 -> 0,.001 -> 0,0 (polyline6)
const payload=km=>({planner:{valid:true},trip:{status:0,summary:{length:km,time:1200},legs:[{shape,maneuvers:[]}]}});
test('self-hosted round trip is a single POST with requirements and no public fallback',async()=>{
 const calls=[];const api=load(async(url,options)=>{calls.push({url,options});return{ok:true,json:async()=>payload(40)};});
 const route=await api.calculateRoundTrip(center,40,90,'twisty',[],{avoidMotorways:true});
 assert.equal(route.roundTrip,true);assert.equal(calls.length,1);assert.equal(calls[0].url,'https://routing.example.test/round-trip');
 assert.equal(calls[0].options.method,'POST');assert.deepEqual(JSON.parse(calls[0].options.body),{center,targetKm:40,direction:90,profile:'twisty',avoidMotorways:true});
});
test('service errors remain visible, with no OSRM fallback even when motorways allowed',async()=>{
 let calls=0;const api=load(async()=>{calls++;return{ok:false,json:async()=>({message:'Map region not ready'})};});
 await assert.rejects(api.snapDraftToRoads(api.buildPointToPoint(center,{latitude:0.01,longitude:0.01},'fast','End'),{avoidMotorways:false}),/Map region not ready/);
 assert.equal(calls,1);
});
test('server owns distance tolerance, closure and start-snapping policy',async()=>{
 const api=load(async()=>({ok:true,json:async()=>payload(50)}));
 const route=await api.calculateRoundTrip(center,40,90,'winding');
 assert.equal(route.roadDistanceKm,50);
 const open=payload(40);open.trip.legs[0].shape='??o}@??o}@';
 const client=load(async()=>({ok:true,json:async()=>open}));
 assert.equal((await client.calculateRoundTrip(center,40,90,'winding')).roundTrip,true);
});
test('pilot token is sent as a bearer header and never added to the URL',async()=>{
 const calls=[];const api=load(async(url,options)=>{calls.push({url,options});return{ok:true,json:async()=>payload(40)};},{EXPO_PUBLIC_ROUTING_TOKEN:' pilot-test-token '});
 await api.calculateRoundTrip(center,40,90,'twisty',[],{avoidMotorways:true});
 assert.equal(calls[0].options.headers.Authorization,'Bearer pilot-test-token');
 assert.equal(calls[0].url,'https://routing.example.test/round-trip');
});
test('invalid pilot credentials surface the API error without public-provider fallback',async()=>{
 let calls=0;const api=load(async()=>{calls++;return{ok:false,json:async()=>({code:'UNAUTHORIZED',message:'This test build does not have valid routing access.'})};});
 await assert.rejects(api.calculateRoundTrip(center,40,90,'winding'),/valid routing access/);
 assert.equal(calls,1);
});
test('round trips require explicit server acceptance, with no client search or fallback',async()=>{
 for(const planner of [undefined,null,{}, {valid:false}, {valid:'true'}, {valid:1}]){
  let calls=0;const data={...payload(40),planner};
  const api=load(async()=>{calls++;return{ok:true,json:async()=>data};});
  await assert.rejects(api.calculateRoundTrip(center,40,90,'winding'),/invalid round-trip response/);
  assert.equal(calls,1);
 }
});
test('server policy rejection stays visible even when its geometry could pass local rules',async()=>{
 let calls=0;
 const api=load(async()=>{calls++;return{ok:false,json:async()=>({...payload(40),message:'No route meets the current routing policy.'})};});
 await assert.rejects(api.calculateRoundTrip(center,40,90,'winding'),/current routing policy/);
 assert.equal(calls,1);
});
test('server approval cannot bypass basic response and navigation integrity checks',async()=>{
 const badCases=[
  null, {}, {...payload(40),trip:null},
  ...[0,-1,NaN,Infinity].map(length=>({...payload(40),trip:{...payload(40).trip,summary:{length,time:1200}}})),
  ...[-1,NaN,Infinity].map(time=>({...payload(40),trip:{...payload(40).trip,summary:{length:40,time}}})),
  ...[[],{},[null],[{shape:123}],[{shape:''}],[{shape:'??'}],
   [{shape:shape+'?'}],[{shape:shape+'!'}],[{shape:shape+'~~~~~~~?'}],
   [{shape,maneuvers:{}}],
   [{shape,maneuvers:[null]}],
   [{shape,maneuvers:[{type:1,instruction:'Turn',begin_shape_index:0,end_shape_index:99}]}],
   [{shape,maneuvers:[{type:1,instruction:'Turn',begin_shape_index:-1,end_shape_index:0}]}],
   [{shape,maneuvers:[{type:1,instruction:'Turn',begin_shape_index:2,end_shape_index:1}]}],
   [{shape,maneuvers:[{type:1,instruction:'Turn',begin_shape_index:0.5,end_shape_index:1}]}],
   [{shape,maneuvers:[{type:1,begin_shape_index:0,end_shape_index:1}]}],
   [{shape:'??o}@??o}@'},{shape}], // Disconnected legs.
  ].map(legs=>({...payload(40),trip:{...payload(40).trip,legs}})),
 ];
 for(const data of badCases){
  const api=load(async()=>({ok:true,json:async()=>data}));
  await assert.rejects(api.calculateRoundTrip(center,40,90,'winding'),/invalid round-trip response/);
 }
});

test('custom start and cone radius are sent and require explicit area acceptance', async () => {
 const origin={latitude:51.2,longitude:0.1};
 let sent;
 const accepted={...payload(40),planner:{valid:true,insideCone:true}};
 const api=load(async(_url,options)=>{sent=JSON.parse(options.body);return {ok:true,json:async()=>accepted};});
 await api.calculateRoundTrip(origin,40,180,'winding',[],{radiusKm:15,avoidMotorways:true});
 assert.deepEqual(sent.center,origin);assert.equal(sent.radiusKm,15);assert.equal(sent.direction,180);
 const old=load(async()=>({ok:true,json:async()=>payload(40)}));
 await assert.rejects(old.calculateRoundTrip(origin,40,180,'winding',[],{radiusKm:15}),/invalid round-trip/);
});
test('angle requests use the new cone field without sending a separately selected radius',async()=>{
 let sent;const api=load(async(_url,options)=>{sent=JSON.parse(options.body);return{ok:true,json:async()=>({...payload(40),planner:{valid:true,insideCone:true}})};});
 await api.calculateRoundTrip(center,40,0,'winding',[],{coneAngleDegrees:60});
 assert.equal(sent.coneAngleDegrees,60);assert.equal(sent.radiusKm,undefined);
});

test('app UK coverage matches the server extract, including the Irish border', async () => {
 const boundary=JSON.parse(fs.readFileSync(path.join(__dirname,'../routing/catalogue/service/uk-boundary.json'),'utf8'));
 const appSource=fs.readFileSync(path.join(__dirname,'../src/utils/routes.ts'),'utf8');
 assert.deepEqual(JSON.parse(appSource.match(/const ukRoutingRings: number\[\]\[\]\[\] = (.*);/)[1]),boundary);
 for(const start of [
  {latitude:51.5,longitude:-0.12}, {latitude:51.48,longitude:-3.18},
  {latitude:55.95,longitude:-3.19}, {latitude:54.597,longitude:-5.93},
  {latitude:60.155,longitude:-1.145},
 ]) {
  const calls=[]; const api=load(async(url)=>{calls.push(url);return {ok:true,json:async()=>payload(40)};});
  await api.snapDraftToRoads(api.buildPointToPoint(start,{...start,latitude:start.latitude+0.01},'fast','End'));
  assert.deepEqual(calls,['https://routing.example.test/route']);
 }
 for(const start of [
  {latitude:53.3498,longitude:-6.2603}, {latitude:48.8566,longitude:2.3522},
  {latitude:50.95,longitude:1.86}, {latitude:52.37,longitude:4.9},
 ]) {
  const calls=[];const api=load(async(url,options)=>{calls.push({url,options});return {ok:true,json:async()=>payload(40)};},{EXPO_PUBLIC_ROUTING_TOKEN:'private-pilot-token'});
  await api.snapDraftToRoads(api.buildPointToPoint(start,{...start,latitude:start.latitude+0.01},'fast','End'));
  assert.equal(calls.length,1);assert.ok(calls[0].url.startsWith('https://valhalla1.openstreetmap.de/route?json='));
  assert.equal(calls[0].options.headers,undefined);
  const request=JSON.parse(new URL(calls[0].url).searchParams.get('json'));
  assert.equal(request.costing,'motorcycle');assert.equal(request.locations[0].search_cutoff,35000);
 }
});

test('a long itinerary keeps the provider chosen from its original start',async()=>{
 for(const start of [{latitude:51.5,longitude:-0.12},{latitude:48.85,longitude:2.35}]) {
  const calls=[];const api=load(async(url)=>{calls.push(url);return{ok:true,json:async()=>payload(40)};});
  const stops=Array.from({length:11},(_,i)=>({id:String(i),name:String(i),latitude:i<8?start.latitude:start.latitude===51.5?48.85:51.5,longitude:i<8?start.longitude:start.latitude===51.5?2.35:-0.12}));
  await api.snapDraftToRoads(api.buildStandardTrip(start,stops,'fast'));
  assert.equal(calls.length,2);
  assert.ok(calls.every(url=>start.latitude===51.5?url==='https://routing.example.test/route':url.startsWith('https://valhalla1.openstreetmap.de/route?json=')));
 }
});

function encodeForeignLoop(points) {
 let lat=0,lon=0,out='';
 const write=delta=>{let n=delta<0?~(delta<<1):delta<<1;while(n>=32){out+=String.fromCharCode((32|(n&31))+63);n>>>=5;}out+=String.fromCharCode(n+63);};
 for(const p of points){const a=Math.round(p.latitude*1e6),b=Math.round(p.longitude*1e6);write(a-lat);write(b-lon);lat=a;lon=b;}
 return out;
}
test('round trips abroad use public Valhalla with the selected directional area',async()=>{
 const start={latitude:48.8566,longitude:2.3522};
 const points=[start,{latitude:48.88,longitude:2.38},{latitude:48.90,longitude:2.35},{latitude:48.88,longitude:2.32},start];
 const calls=[];const data=payload(40);delete data.planner;data.trip.legs[0].shape=encodeForeignLoop(points);
 const api=load(async(url)=>{calls.push(url);return{ok:true,json:async()=>data};});
 const result=await api.calculateRoundTrip(start,40,0,'winding',[],{coneAngleDegrees:120});
 assert.equal(result.roundTrip,true);assert.equal(calls.length,1);
 assert.ok(calls[0].startsWith('https://valhalla1.openstreetmap.de/route?json='));
 const outside={...data,trip:{...data.trip,legs:[{shape:encodeForeignLoop(points.map(p=>({...p,latitude:p.latitude-1}))),maneuvers:[]}]}};
 const rejected=load(async()=>({ok:true,json:async()=>outside}));
 await assert.rejects(rejected.calculateRoundTrip(start,40,0,'winding',[],{coneAngleDegrees:120}),/No round trip/);
});
