"use strict"
const fs=require("node:fs"),vm=require("node:vm"),assert=require("node:assert/strict")
const html=fs.readFileSync("webui/index.html","utf8")
const tags=[],ids=new Map(),calls=[]
function element(tag){
  return {tag,dataset:{},children:[],value:"",textContent:"",classList:{toggle(){}},
    append(...children){for(const child of children)this.children.push(...(child.tag==="fragment"?child.children:[child]))},replaceChildren(...children){this.children=children},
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
const document={getElementById:$,createElement:element,createDocumentFragment:()=>element("fragment"),querySelectorAll(q){
  if(q.startsWith("[data-"))return tags.filter(t=>q.slice(6,-1) in t.dataset)
  return tags.filter(t=>q.split(",").includes(t.tag))
}}
const window={scrollTo(){},addEventListener(){}}
let runtime="offline",status="Offline · tun",items={},autoBoot="true",ipv6="false",share="false",net="ipset：未知\nDNS：<未检测>",fail=""
let installed="",recoveryMode="true",record=""
const tag="android-arm64-v0.1.1+3-root-tun.1",sha256="a".repeat(64),release={tag,sha256,size:123456}
const ksu=window.ksu={exec(cmd,options,cb){
  const op=cmd.split("ctl.sh ")[1];calls.push(op)
  if(op==="ipv6-set true"||op==="ipv6-set false")ipv6=op.split(" ")[1]
  if(op===fail)return window[cb](1,"","失败")
  if(op==="dns-share-set true"||op==="dns-share-set false")share=op.split(" ")[1]
  if(op.startsWith("autostart-set "))autoBoot=op.split(" ")[1]
  if(op===`core-install ${tag} ${sha256}`)installed=tag
  if(op==="core-reset")installed=""
  if(op.startsWith("recovery-set "))recoveryMode=op.split(" ")[1]
  const output={status,"recovery-get":recoveryMode+"\n"+record,"dns-mode":"redir-host","smoke-check":"自检完成","runtime-config":runtime,"network-summary":`${ipv6} ${share} deny 1 ${autoBoot}`,"dns-share-get":share,"net-info":net,"ipv6-get":ipv6,"cn-info":"01\n4000\n1200\n2026-12-31",
    "core-check":JSON.stringify({installed,tun:installed===tag,...release}),"core-status":JSON.stringify({installed}),
    "tune-get":JSON.stringify({mode:"inherit",limit:0,margin:0,interval:300,tolerance:0}),
    pressure:JSON.stringify({rss:2048,peak:-1,available:4096,uptime:100,armed:3,gentle:2,active:0,eased:1,events:["压力缓解"]}),"sub-list":JSON.stringify({items,active:"1",fake:true}),metrics:"3720 2048",
    "app-labels":"org.a\t应用甲","list-apps":"deny\nold.missing\n--\norg.a 10002 user\norg.b 10002 system\nsys.low 99 system",
    "log core":"窗口 2 行\n[警告] DNS：超时\n[信息] TCP 域名#1:443 · MATCH → Proxy 代理组","log previous":"[信息] 核心：已启动",
    diagnose:"服务：正常\n路由：已检测到",backups:"20261231T010101-123456789Z-1234\ninvalid;id"}
  window[cb](0,output[op]||"","")
}}
const context=vm.createContext({window,document,ksu,confirm:()=>true,alert:assert.fail,TextEncoder,btoa,setTimeout,clearTimeout})
vm.runInContext(fs.readFileSync("webui/control.js","utf8"),context)
const tick=()=>new Promise(resolve=>setImmediate(resolve))
async function test(){
  await tick();assert.equal($("state").textContent,"核心已停止");assert.equal($("welcome").hidden,false)
  const toggleBoot=async value=>{$("autostart").checked=value;await $("autostart").onchange()}
  assert(!$("autostart").disabled&&$("autostart").checked)
  await toggleBoot(false);assert(!$("autostart").checked)
  fail="autostart-set true";await toggleBoot(true);assert(!$("autostart").checked);fail=""
  assert.match($("autostartState").textContent,/失败/)
  const toggleRecovery=async checked=>{$("recovery").checked=checked;await $("recovery").onchange()}
  assert(!$("recovery").disabled&&$("recovery").checked)
  assert.match($("recoveryRecord").textContent,/暂无恢复记录/)
  await toggleRecovery(false);assert(!$("recovery").checked);assert.equal(recoveryMode,"false")
  fail="recovery-set true";await toggleRecovery(true);assert(!$("recovery").checked);fail=""
  assert.match($("recoveryState").textContent,/失败/)
  fail="recovery-get";await $("refresh").onclick();assert($("recovery").disabled);fail=""
  record="12:34 核心异常退出，已恢复";await $("refresh").onclick()
  assert.equal($("recoveryRecord").textContent,"最近恢复记录："+record)
  const toggleShare=async checked=>{$("dnsShare").checked=checked;await $("dnsShare").onchange()}
  const writesShare=()=>calls.filter(op=>op.startsWith("dns-share-set"))
  assert(!$("dnsShare").checked&&!$("dnsShare").disabled)
  await toggleShare(true);assert($("dnsShare").checked)
  await toggleShare(false);assert(!$("dnsShare").checked)
  assert.deepEqual(writesShare(),["dns-share-set true","dns-share-set false"])
  share="unknown";await $("refresh").onclick();assert($("dnsShare").disabled)
  await toggleShare(true);assert.equal(writesShare().length,2)
  share="false";await $("refresh").onclick()
  fail="dns-share-set true";await toggleShare(true);assert(!$("dnsShare").checked);fail=""
  const toggle6=async checked=>{$("ipv6").checked=checked;await $("ipv6").onchange()}
  const writes6=()=>calls.filter(op=>op.startsWith("ipv6-set"))
  assert(!$("ipv6").checked&&!$("ipv6").disabled);assert.match($("hint").textContent,/仅 IPv4/)
  status="Offline · tproxy";await $("refresh").onclick()
  assert(!calls.some(op=>op.startsWith("core-")))
  $("coreDetails").open=true;$("coreDetails").ontoggle();await tick()
  assert.equal(calls.at(-1),"core-status");assert($("coreReset").disabled)
  release.bundled=sha256;await $("coreCheck").onclick()
  assert($("coreInstall").hidden&&$("coreInstall").disabled);assert.match($("coreMessage").textContent,/内置核心已是最新/)
  delete release.bundled
  await $("coreCheck").onclick();assert.match($("coreCandidate").textContent,/SHA-256/);assert(!$("coreInstall").disabled)
  const cmd=`core-install ${tag} ${sha256}`
  context.confirm=text=>{assert(text.includes(sha256)&&text.includes("Root")&&text.includes("fallenleave0620/Concord-for-Android"));return false}
  await $("coreInstall").onclick();assert(!calls.includes(cmd))
  context.confirm=()=>true;await $("coreInstall").onclick()
  assert(calls.includes(cmd));assert(!$("coreReset").disabled);assert($("coreCurrent").textContent.includes(tag))
  await $("coreReset").onclick();assert(calls.includes("core-reset"));assert($("coreReset").disabled)
  release.tag=tag+";id";await $("coreCheck").onclick();assert($("coreInstall").disabled);release.tag=tag
  release.sha256=sha256+";id";await $("coreCheck").onclick();assert($("coreInstall").disabled);release.sha256=sha256
  await $("coreCheck").onclick();fail="core-check";await $("coreCheck").onclick();assert($("coreInstall").disabled);fail=""
  assert($("cn6").checked&&$("cn6").disabled&&$("warnDNS").hidden)
  $("cn4").checked=true;$("cn4").onchange();await $("applyCN").onclick();assert(calls.includes("cn-set 11"))
  await toggle6(true);assert($("ipv6").checked&&$("cn6").checked&&!$("cn6").disabled&&!$("warnDNS").hidden)
  assert.match($("hint").textContent,/双栈/);await toggle6(false)
  assert.deepEqual(writes6(),["ipv6-set true","ipv6-set false"])
  status="Offline · tun";ipv6="unknown";await $("refresh").onclick();assert($("ipv6").disabled)
  assert.match($("ipv6State").textContent,/读取失败/);await toggle6(true);assert.equal(writes6().length,2)
  ipv6="false";await $("refresh").onclick()
  $("firstSub").onclick();assert.equal($("formSub").hidden,false);assert.equal($("advanced").open,false)
  vm.runInContext('readOpts({Override:true,ModuleDNS:true,Servers:"9.9.9.9"})',context)
  assert($("manualDNS").hidden&&!$("moduleDNSHint").hidden)
  $("ModuleDNS").checked=false;$("ModuleDNS").onchange()
  assert(!$("manualDNS").hidden);assert.equal($("Servers").value,"9.9.9.9")
  $("resetDNS").onclick();assert(!$("Override").checked&&$("dnsFields").hidden);$("cancelSub").onclick()
  const onMore=document.querySelectorAll("[data-go]")[3]
  onMore.onclick();assert(!calls.includes("net-info"))
  assert(!calls.includes("runtime-config"));await $("readRuntime").onclick()
  assert.match($("runtimeState").textContent,/未运行/);assert($("runtimeYaml").hidden)
  runtime="paused tun 42 deny none\nipv6: false";await $("readRuntime").onclick()
  assert.match($("runtimeState").textContent,/已暂停接管/);assert.equal($("runtimeYaml").textContent,"ipv6: false")
  runtime="online tun 42 deny shared\ndns:\n  enable: true\nrules:\n  - MATCH,Proxy";await $("readRuntime").onclick()
  assert.deepEqual($("runtimeSection").children.map(o=>o.value),["","dns","rules"])
  $("runtimeSection").value="rules";$("runtimeSection").onchange();assert.equal($("runtimeYaml").textContent,"rules:\n  - MATCH,Proxy")
  $("runtimeQuery").value="match";$("runtimeQuery").oninput();assert.match($("runtimeYaml").textContent,/^4 │ .*MATCH/)
  $("runtimeQuery").value="enable";$("runtimeQuery").oninput();assert($("runtimeYaml").hidden)
  fail="runtime-config";await $("readRuntime").onclick();assert.equal($("runtimeYaml").textContent,"");fail=""
  assert($("runtimeTools").hidden);assert.equal($("runtimeQuery").value,"")
  const pending=$("readRuntime").onclick();$("hideRuntime").onclick();await pending;assert($("runtimeYaml").hidden)
  runtime="online tun 42 deny shared\nipv6: false";await $("readRuntime").onclick()
  assert.match($("runtimeState").textContent,/共享系统 DNS/);$("hideRuntime").onclick();assert($("runtimeYaml").hidden)
  await $("refreshNet").onclick();assert.equal($("netInfo").textContent,net)
  fail="net-info";await $("refreshNet").onclick();assert.match($("netInfo").textContent,/读取失败/);fail=""
  net="";await $("refreshNet").onclick();assert.match($("netInfo").textContent,/未返回/)
  $("tuning").open=true;$("tuning").ontoggle();await tick()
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
  status="Online · tproxy · PID 42";ipv6="true";await $("refresh").onclick()
  assert.match($("dnsMode").textContent,/Redir-Host/);assert($("warnDNS").hidden)
  await vm.runInContext('tool("smoke-check")',context);assert.equal($("report").textContent,"自检完成")
  ipv6="false";status="Online · tun · PID 42 · Paused"
  items={1:{host:"example.org",updated:"2026-12-30T00:00:00Z",settings:{Name:"示例"},count:5,usage:{used:0,total:100}}}
  await $("refresh").onclick();assert.equal($("pause").textContent,"恢复代理");assert.equal($("memory").textContent,"2 MiB")
  installed="android-arm64-v0.1.1+3";await $("coreCheck").onclick();assert.match($("coreCurrent").textContent,/当前使用内置核心/)
  installed=tag;await $("coreCheck").onclick();assert.match($("coreCurrent").textContent,/支持 Root TUN/)
  assert($("coreInstall").disabled&&$("coreReset").disabled)
  const before=calls.length;await $("coreInstall").onclick();await $("coreReset").onclick();assert.equal(calls.length,before)
  assert($("tuneSave").disabled);await $("tuneSave").onclick();assert.equal(saves().length,1)
  assert($("ipv6").disabled);await toggle6(true);assert.equal(writes6().length,2)
  assert($("dnsShare").disabled);await toggleShare(true);assert.equal(writesShare().length,3)
  assert(!$("autostart").disabled);await toggleBoot(true);assert($("autostart").checked)
  assert.match($("summary").textContent,/5 个静态节点/);assert($("cards").children[0].children.some(x=>x.tag==="progress"))
  status="Online · tun · PID 42";await $("pause").onclick();assert(calls.includes("resume"))
  assert($("tuneSave").disabled);await $("tuneSave").onclick();assert.equal(saves().length,1)
  assert(!$("recovery").disabled);await toggleRecovery(true);assert.equal(recoveryMode,"true")
  assert(!$("autostart").disabled);await toggleBoot(false);assert.equal(autoBoot,"false")
  assert.match($("routeInfo").textContent,/仅 IPv4/);assert($("ipv6").disabled);await toggle6(true);assert.equal(writes6().length,2)
  assert($("dnsShare").disabled);await toggleShare(true);assert.equal(writesShare().length,3)
  assert(!calls.includes("list-apps")&&!calls.includes("app-labels"))
  const tabs=document.querySelectorAll("[data-go]");assert.equal(tabs.length,4)
  const frames=[];window.requestAnimationFrame=fn=>frames.push(fn)
  const flushFrames=()=>{while(frames.length)frames.shift()()}
  tabs[2].onclick();tabs[0].onclick();flushFrames();await tick()
  assert(!calls.includes("list-apps"),"leaving before paint should skip enumeration")
  tabs[2].onclick();assert(!$("appLoading").hidden);flushFrames();await tick();flushFrames();await tick()
  delete window.requestAnimationFrame
  $("query").value="应用甲";$("query").oninput();$("selectMatches").onclick()
  assert.equal(vm.runInContext("value()",context),"deny old.missing org.a org.b")
  $("invertMatches").onclick();assert.equal(vm.runInContext("value()",context),"deny old.missing")
  const scans=()=>calls.filter(op=>op==="list-apps").length
  assert.equal(scans(),1)
  tabs[0].onclick();tabs[2].onclick();await tick();assert.equal(scans(),1)
  $("query").value=""
  const big="deny\n--\n"+Array.from({length:1500},(_,i)=>`org.test${i} ${11000+i} user`).join("\n")
  context.big=big;vm.runInContext("load(big);draw()",context)
  assert.equal($("list").children.length,32)
  const first=$("list").children[0]
  $("list").scrollTop=800;$("list").clientHeight=400;$("list").scrollHeight=1300
  vm.runInContext("moreRows()",context);assert.equal($("list").children.length,64)
  $("selectMatches").onclick();assert.equal(vm.runInContext("chosen.size",context),1500)
  assert.equal($("list").children[0],first)
  $("invertMatches").onclick();assert.equal(vm.runInContext("chosen.size",context),0)
  $("query").value="org.test1499";$("query").oninput();assert.equal($("list").children.length,1)
  tabs[0].onclick()
  $("logType").value="core";$("logs").open=true;await $("logs").ontoggle()
  assert.match($("report").textContent,/TCP/);assert.match($("logSummary").textContent,/窗口/)
  $("logCategory").value="issues";$("logCategory").onchange();assert.equal($("report").textContent,"[警告] DNS：超时")
  $("filter").value="超时";await $("logType").onchange();assert.equal($("filter").value,"超时")
  $("logType").value="previous";await $("logType").onchange();assert.equal($("report").textContent,"[信息] 核心：已启动")
  fail="log previous";await $("logType").onchange();assert($("results").hidden);fail=""
  await vm.runInContext('tool("diagnose")',context);$("filter").value="路由";$("filter").oninput();assert.equal($("report").textContent,"路由：已检测到")
  await vm.runInContext('tool("backups")',context);assert.equal($("versions").children.length,1)
  status="Online · mixed · PID 43";await $("refresh").onclick();assert($("pause").hidden&&$("appEditor").hidden)
  items[2]={...items[1]};await $("refresh").onclick()
  const start=calls.length
  await $("updateAll").onclick()
  assert.deepEqual(calls.slice(start).filter(op=>op.startsWith("sub-update")),["sub-update-all"])
  console.log("PASS: WebUI shared DNS, net-info, IPv6, onboarding, metrics, pause, subscription usage, app selection, diagnostics, backups, tuning and pressure")
}
test().catch(e=>{console.error(e);process.exitCode=1})
