"use strict"
const fs=require("node:fs"),vm=require("node:vm"),assert=require("node:assert/strict")
const html=fs.readFileSync("webui/index.html","utf8")
const tags=[],ids=new Map(),calls=[]
function element(tag){
  return {tag,dataset:{},children:[],value:"",textContent:"",classList:{toggle(){}},
    append(...children){this.children.push(...children)},replaceChildren(...children){this.children=children},
    getBoundingClientRect(){return {height:0}},setAttribute(k,v){this[k]=v},
    addEventListener(){},scrollIntoView(){},querySelectorAll(){return []}}
}
for(const [,tag,attrs] of html.matchAll(/<([a-z0-9]+)\b([^>]*)>/g)){
  const node=element(tag);tags.push(node)
  for(const [,key,value] of attrs.matchAll(/\b(id|data-[a-z]+)(?:="([^"]*)")?/g)){
    if(key==="id"){assert(!ids.has(value));ids.set(value,node);node.id=value}
    else node.dataset[key.slice(5)]=value||""
  }
}
const $=id=>{assert(ids.has(id),id);return ids.get(id)}
const document={getElementById:$,createElement:element,querySelectorAll(q){
  if(q.startsWith("[data-"))return tags.filter(t=>q.slice(6,-1) in t.dataset)
  return tags.filter(t=>q.split(",").includes(t.tag))
}}
const window={scrollTo(){},addEventListener(){}}
let status="Offline · tun",items={}
const ksu=window.ksu={exec(cmd,options,cb){
  const op=cmd.split("ctl.sh ")[1];calls.push(op)
  const output={status,
    "tune-get":JSON.stringify({mode:"inherit",limit:0,margin:0,interval:300,tolerance:0}),
    pressure:JSON.stringify({rss:2048,peak:-1,available:4096,uptime:100,armed:3,gentle:2,active:0,eased:1,events:["压力缓解"]}),"sub-list":JSON.stringify({items,active:"1"}),metrics:"3720 2048",
    "app-labels":"org.a\t应用甲","list-apps":"deny\nold.missing\n--\norg.a 10002 user\norg.b 10002 system\nsys.low 99 system",
    diagnose:"服务：正常\n路由：已检测到",backups:"20261231T010101-123456789Z-1234\ninvalid;id"}
  window[cb](0,output[op]||"","")
}}
const context=vm.createContext({window,document,ksu,confirm:()=>true,alert:assert.fail,TextEncoder,btoa,setTimeout,clearTimeout})
vm.runInContext(fs.readFileSync("webui/control.js","utf8"),context)
const tick=()=>new Promise(resolve=>setImmediate(resolve))
async function test(){
  await tick();assert.equal($("state").textContent,"核心已停止");assert.equal($("welcome").hidden,false)
  $("firstSub").onclick();assert.equal($("formSub").hidden,false);assert.equal($("advanced").open,false);$("cancelSub").onclick()
  const onMore=document.querySelectorAll("[data-go]")[3]
  onMore.onclick();$("tuning").open=true;$("tuning").ontoggle();await tick()
  assert.equal($("memMode").value,"inherit");assert($("thresholds").hidden)
  assert.equal($("smartInterval").value,"300")
  $("memMode").value="gentle";$("memMode").onchange();assert(!$("thresholds").hidden)
  const saves=()=>calls.filter(cmd=>cmd.startsWith("tune-set "))
  for(const [id,value] of [["memLimit","63"],["memMargin","4097"],["smartInterval","29"],["smartTolerance","2001"],["smartTolerance",""]]){
    const old=$(id).value;$(id).value=value;await $("tuneSave").onclick();assert.match($("tuneMessage").textContent,/失败/);$(id).value=old
  }
  assert.equal(saves().length,0)
  $("memMode").value="active";$("memMode").onchange();$("memLimit").value="256"
  $("memMargin").value="64";await $("tuneSave").onclick();assert.equal(saves().length,0);$("memMargin").value="0"
  context.confirm=()=>false;await $("tuneSave").onclick();assert.equal(saves().length,0)
  context.confirm=()=>true;await $("tuneSave").onclick()
  assert.deepEqual(JSON.parse(atob(saves()[0].slice(9))),{mode:"active",limit:256,margin:0,interval:300,tolerance:0})
  await $("pressureRead").onclick();assert.equal($("memRss").textContent,"2 MiB");assert.equal($("memPeak").textContent,"—")
  assert.match($("pressureCounts").textContent,/温和保护：2 次/);assert.equal($("pressureEvents").textContent,"压力缓解")
  status="Online · tun · PID 42 · Paused"
  items={1:{host:"example.org",updated:"2026-12-30T00:00:00Z",settings:{Name:"示例"},count:5,usage:{used:0,total:100}}}
  await $("refresh").onclick();assert.equal($("pause").textContent,"恢复代理");assert.equal($("memory").textContent,"2 MiB")
  assert($("tuneSave").disabled);await $("tuneSave").onclick();assert.equal(saves().length,1)
  assert.match($("summary").textContent,/5 个静态节点/);assert($("cards").children[0].children.some(x=>x.tag==="progress"))
  status="Online · tun · PID 42";await $("pause").onclick();assert(calls.includes("resume"))
  assert($("tuneSave").disabled);await $("tuneSave").onclick();assert.equal(saves().length,1)
  const tabs=document.querySelectorAll("[data-go]");assert.equal(tabs.length,4);tabs[2].onclick();await tick()
  $("query").value="应用甲";$("query").oninput();$("selectMatches").onclick()
  assert.equal(vm.runInContext("value()",context),"deny old.missing org.a org.b")
  $("invertMatches").onclick();assert.equal(vm.runInContext("value()",context),"deny old.missing")
  await vm.runInContext('tool("diagnose")',context);$("filter").value="路由";$("filter").oninput();assert.equal($("report").textContent,"路由：已检测到")
  await vm.runInContext('tool("backups")',context);assert.equal($("versions").children.length,1)
  status="Online · mixed · PID 43";await $("refresh").onclick();assert($("pause").hidden&&$("appEditor").hidden)
  console.log("PASS: WebUI onboarding, metrics, pause, subscription usage, app selection, diagnostics, backups, tuning and pressure")
}
test().catch(e=>{console.error(e);process.exitCode=1})
