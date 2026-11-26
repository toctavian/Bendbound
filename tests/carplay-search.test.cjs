const { test } = require('node:test');
const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const ts = require('typescript');
function load(file, imports) {
 const mod={exports:{}};
 new Function('require','module','exports',ts.transpileModule(readFileSync(file,'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS}}).outputText)(name=>imports[name],mod,mod.exports);
 return mod.exports;
}
const center={latitude:51.5,longitude:-0.12};
const destination={id:'place',name:'Destination',address:'Selected address',latitude:51.6,longitude:-0.2};
const settings={routingProfile:'twisty',avoidMotorways:true};
function harness({routed=true}={}) {
 const calls=[];
 const api=load('src/services/carplay/search.ts',{
  '@/utils/places':{fetchPlaceSuggestions:async(...args)=>{calls.push(['search',...args]);return[destination];}},
  '@/utils/routes':{buildPointToPoint:(...args)=>{calls.push(['draft',...args]);return {route:[args[0],args[1]],profile:args[2]};},snapDraftToRoads:async(...args)=>{calls.push(['route',...args]);return args[0];}},
  './routes':{carPlayRoute:route=>routed?{...route,id:'routed'}:null},
 });
 return {calls,...api};
}
test('CarPlay search uses the phone provider with the current GPS bias',async()=>{
 const h=harness(),signal=new AbortController().signal;
 assert.deepEqual(await h.executeCarPlayRequest({id:'1',kind:'search',query:'Cafe',center},settings,signal),{places:[destination]});
 assert.deepEqual(h.calls,[['search','Cafe',center,signal]]);
});
test('CarPlay routes from GPS to the exact selected result with the rider preferences',async()=>{
 const h=harness();
 const result=await h.executeCarPlayRequest({id:'1',kind:'route',center,destination},settings,new AbortController().signal);
 assert.equal(result.route.id,'routed');assert.deepEqual(result.route.stops,[destination]);
 assert.deepEqual(h.calls[0],['draft',center,destination,'twisty','Destination']);
 assert.deepEqual(h.calls[1][2],{avoidMotorways:true});
});
test('invalid locations and routes without maneuver guidance do not become previews',async()=>{
 const h=harness({routed:false});
 await assert.rejects(h.executeCarPlayRequest({id:'1',kind:'route',center,destination},settings,new AbortController().signal),/turn instructions/);
 await assert.rejects(h.executeCarPlayRequest({id:'1',kind:'search',center:{latitude:NaN,longitude:0}},settings,new AbortController().signal),/GPS/);
 await assert.rejects(h.executeCarPlayRequest({id:'1',kind:'route',center,destination:{...destination,longitude:181}},settings,new AbortController().signal),/valid destination/);
});
test('cancelled work cannot start requests or publish a preview',async()=>{
 const h=harness(),controller=new AbortController();controller.abort();
 await assert.rejects(h.executeCarPlayRequest({id:'1',kind:'route',center,destination},settings,controller.signal),/cancelled/);
 assert.equal(h.calls.length,0);
});
