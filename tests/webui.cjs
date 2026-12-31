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
  const output={status,"sub-list":JSON.stringify({items,active:"1"}),metrics:"3720 2048",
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
  status="Online · tun · PID 42 · Paused"
  items={1:{host:"example.org",updated:"2026-12-30T00:00:00Z",settings:{Name:"示例"},count:5,usage:{used:0,total:100}}}
  await $("refresh").onclick();assert.equal($("pause").textContent,"恢复代理");assert.equal($("memory").textContent,"2 MiB")
  assert.match($("summary").textContent,/5 个静态节点/);assert($("cards").children[0].children.some(x=>x.tag==="progress"))
  status="Online · tun · PID 42";await $("pause").onclick();assert(calls.includes("resume"))
  const tabs=document.querySelectorAll("[data-go]");assert.equal(tabs.length,4);tabs[2].onclick();await tick()
  $("query").value="应用甲";$("query").oninput();$("selectMatches").onclick()
  assert.equal(vm.runInContext("value()",context),"deny old.missing org.a org.b")
  $("invertMatches").onclick();assert.equal(vm.runInContext("value()",context),"deny old.missing")
  await vm.runInContext('tool("diagnose")',context);$("filter").value="路由";$("filter").oninput();assert.equal($("report").textContent,"路由：已检测到")
  await vm.runInContext('tool("backups")',context);assert.equal($("versions").children.length,1)
  status="Online · mixed · PID 43";await $("refresh").onclick();assert($("pause").hidden&&$("appEditor").hidden)
  console.log("PASS: WebUI onboarding, metrics, pause, subscription usage, app selection, diagnostics and backups")
}
test().catch(e=>{console.error(e);process.exitCode=1})
