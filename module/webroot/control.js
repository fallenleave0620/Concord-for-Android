const ctl = "sh /data/adb/modules/concord_root/ctl.sh "
const actions = ["start","stop","restart","status","panel","mode tun","mode tproxy","mode redir","mode mixed"]
function run(cmd) {
  return new Promise((resolve,reject)=>{
    const id="concord_"+ (++serial)
    const timer=setTimeout(()=>{delete window[id];reject(Error("操作超时，请刷新状态"))},120000)
    window[id]=(code,out,err)=>{clearTimeout(timer);delete window[id];if(+code)reject(Error(err||out||"操作失败"));else resolve(out.trim())}
    ksu.exec(cmd,"{}",id)
  })
}

let serial=0,mode="",online=false,kind="all",only=false,busy=false,saved="",groups=[],chosen=new Set()
const $=id=>document.getElementById(id)
const hints={tun:"双栈虚拟网卡 · TCP / UDP",tproxy:"双栈透明代理 · TCP / UDP",redir:"仅接管 IPv4 TCP",mixed:"仅手动代理 · HTTP / SOCKS5 端口 7890"}
const validPkg=p=>/^[a-zA-Z0-9_.]+$/.test(p)
function value(){return [kind,...[...chosen].sort()].join(" ")}
let library={active:"",items:{}},editing=null
const dropKeys=["DropPolicy","DropProxy","DropFilter","DropFallback"]
const dnsKeys=["Mode","Respect","Servers","Defaults","Fallback","Direct","Range"]
const enc=o=>btoa(Array.from(new TextEncoder().encode(JSON.stringify(o)),n=>String.fromCharCode(n)).join(""))
function warnDNS(){
 const fake=library.fake
 $("warnDNS").hidden=!(mode==="tproxy"&&fake&&cnSaved&&cnSaved!=="00")
}
function cards(){
 const box=$("cards");box.replaceChildren()
 const entries=Object.entries(library.items)
 $("subCount").textContent=entries.length?`已合并 ${entries.length} 份订阅` : "当前使用本地配置"
 $("groupInfo").hidden=$("openGroups").hidden=!entries.length
 $("updateAll").hidden=!entries.length
 for(const [ID,item] of entries){
  const card=document.createElement("section"), primary=ID===library.active
  box.append(card)
  if(primary)card.className="active"
  const add=(tag,str)=>{const el=document.createElement(tag);el.textContent=str;card.append(el);return el}
  add("h2",item.settings.Name)
  add("small",(primary?"DNS 主来源 · ":"")+(item.settings.Override?"已开启 DNS 覆写":item.fallback?"无 DNS · 模块默认":"遵循订阅 DNS"))
  add("p",item.host+" · "+new Date(item.updated).toLocaleString())
  const row=add("div","");row.className="row"
  const button=(text,fn)=>{const el=document.createElement("button");el.textContent=text;el.onclick=fn;row.append(el)}
  button("编辑",()=>editSub(ID))
  button("更新",()=>subOp("update",{ID}))
  button("删除",()=>{
   const after=entries.length===1?"将恢复本地配置。":primary?"下一份订阅将成为 DNS 主来源。":""
   if(confirm(`删除「${item.settings.Name}」及其覆写设置？${after}`))subOp("delete",{ID})
  })
  if(!primary){
   const choose=add("button","设为 DNS 主来源")
   choose.className="chooseDNS"
   choose.onclick=()=>subOp("select",{ID})
  }
 }
 warnDNS()
}
function closeSub(){editing=null;$("URL").value="";$("rawDNS").textContent="";$("formSub").hidden=true;$("library").hidden=$("cards").hidden=false}
function readOpts(o){
 $("Override").checked=!!o.Override;$("dnsFields").hidden=!o.Override
 for(const k of dnsKeys)$(k).value=o[k]||""
 for(const k of dropKeys)$(k).checked=!o[k]
}
function editSub(id){
 editing=id;const entry=library.items[id], o=entry?.settings||{}
 $("subTitle").textContent=id?"编辑订阅":"添加订阅";$("Name").value=o.Name||"";$("URL").value=""
 $("remoteHost").textContent=id?entry.host+" · 地址留空则不更换":"仅 HTTPS · 最大 4 MiB"
 $("rawDNS").hidden=true;$("seeDNS").hidden=!id;readOpts(o)
 $("formSub").hidden=false;$("library").hidden=$("cards").hidden=true;window.scrollTo(0,0)
}
async function subOp(op,data){
 if(busy)return
 if((saved&&mode!=="mixed"&&value()!==saved)||(cnSaved&&flags()!==cnSaved)){alert("请先保存应用或绕过设置");return}
 busy=true;buttons();$("note").textContent="正在校验订阅…"
 try{
   if(op==="all"){
    let count=0,failed=[]
    for(const [ID,item] of Object.entries(library.items)){try{await run(ctl+"sub-update "+enc({ID}));count++}catch{failed.push(item.settings.Name)}}
    $("note").textContent=`已更新 ${count} 个`+(failed.length?"，失败："+failed.join("、"):"")
   }else{
    await run(ctl+"sub-"+op+" "+enc(data));$("note").textContent=op==="select"?"已更新 DNS 主来源，全部节点仍可用":"已保存变更"
   }
   closeSub();await refresh()
 }catch(e){$("note").textContent=e.message}finally{busy=false;buttons()}
}
$("openGroups").onclick=()=>act("panel")
$("addSub").onclick=()=>editSub("")
$("cancelSub").onclick=closeSub
$("Override").onchange=()=>$("dnsFields").hidden=!$("Override").checked
$("resetDNS").onclick=()=>readOpts({})
$("updateAll").onclick=()=>subOp("all")
$("seeDNS").onclick=async()=>{
 const raw=$("rawDNS");if(!raw.hidden){raw.hidden=true;raw.textContent="";return}
 const id=editing;try{const data=await run(ctl+"sub-dns "+enc({ID:id}));if(id!==editing||page!=="subs")return;raw.textContent=data==="null"?"未提供 DNS，使用模块默认":JSON.stringify(JSON.parse(data),null,2);raw.hidden=false}catch(e){$("note").textContent=e.message}
}
$("saveSub").onclick=()=>{
 const o={ID:editing,Name:$("Name").value.trim(),URL:$("URL").value.trim(),Override:$("Override").checked}
 if(!o.Name||(!o.ID&&!o.URL)){alert("请填写名称和地址");return}
 for(const k of dnsKeys)o[k]=$(k).value.trim()
 for(const k of dropKeys)o[k]=!$(k).checked
 subOp("save",o)
}
let page="home", cnSaved=""
const tabs=[...document.querySelectorAll("[data-go]")]
const flags=()=>Number($("cn4").checked).toString()+Number($("cn6").checked)
function showPage(next){
  for(const b of tabs){
    const id=b.dataset.go
    b.hidden=id==="cn"?mode!=="tproxy":id==="apps"?!["tun","redir","tproxy"].includes(mode):false
    if(b.hidden&&id===next)next="home"
  }
  for(const b of tabs)b.setAttribute("aria-current",next===b.dataset.go?"page":"false")
  for(const p of document.querySelectorAll("[data-page]"))p.hidden=p.id!==next
  $("sources").hidden=next!=="cn"
  if(next!=="subs"){$("rawDNS").hidden=true;$("rawDNS").textContent=""}
  if(next!=="dashboard")$("token").textContent=""
  page=next;window.scrollTo(0,0)
  if(page==="apps")loadLabels()
}
for(const b of tabs)b.onclick=()=>showPage(b.dataset.go)
for(const id of ["cn4","cn6"])$(id).onchange=buttons
$("applyCN").onclick=()=>act("cn-set")
$("updateCN").onclick=()=>act("cn-update")
showPage(page)
function buttons(){
  const readyCN=mode==="tproxy"&&!!cnSaved
  document.querySelectorAll("button,input,textarea,select").forEach(b=>b.disabled=busy||b.dataset.locked==="1")
  $("applyCN").disabled=busy||!readyCN||flags()===cnSaved
  $("updateCN").disabled=busy||!readyCN||flags()!==cnSaved
  $("save").disabled=busy||saved===value()||(kind==="allow"&&!groups.some(g=>+g.uid>=10000&&g.names.some(p=>chosen.has(p))))
  $("openGroups").disabled=$("panel").disabled=$("restart").disabled=busy||!online
  $("power").disabled=busy||!mode
}
// Fetch labels once on demand. Only package IDs from the catalog can be saved.
const appLabels=new Map()
let loadingLabels=false
async function loadLabels(){
  if(loadingLabels||appLabels.size)return
  loadingLabels=true
  try{
    const raw=await run(ctl+"app-labels")
    for(const line of raw.split(/\r?\n/)){
      const [pkg,label]=line.split("\t")
      if(validPkg(pkg)&&label)appLabels.set(pkg,label)
    }
  }catch{ /* Keep the catalog usable on ROMs that restrict app_process. */ }
  finally{loadingLabels=false}
  if(page==="apps")draw()
}
const appAliases=new Map(Object.entries({
  "com.tencent.mm":"微信","com.tencent.mobileqq":"QQ","com.eg.android.AlipayGphone":"支付宝",
  "com.android.chrome":"Chrome","org.mozilla.firefox":"Firefox","com.android.settings":"设置",
  "com.android.systemui":"系统界面","com.google.android.gms":"Google Play 服务",
  "com.android.vending":"Google Play 商店","com.google.android.youtube":"YouTube",
  "org.telegram.messenger":"Telegram","com.taobao.taobao":"淘宝","com.jingdong.app.mall":"京东",
  "tv.danmaku.bili":"哔哩哔哩","com.ss.android.ugc.aweme":"抖音","com.xingin.xhs":"小红书"
}))
let scope="all"
function draw(){
  $("help").textContent=({all:"接管全部普通应用。可预选名单，切换黑白名单后生效。",deny:"选中的应用绕过代理，其余接管。",allow:"只接管选中的应用，至少选择一个可代理应用。"})[kind]+" 共享 UID 同时生效，UID 低于 10000 的系统服务仅展示。"
  document.querySelectorAll("[data-type]").forEach(b=>b.setAttribute("aria-pressed",b.dataset.type===kind))
  document.querySelectorAll("[data-scope]").forEach(b=>b.setAttribute("aria-pressed",b.dataset.scope===scope))
  const list=$("list"), q=$("query").value.trim().toLowerCase()
  list.replaceChildren(); let count=0
  for(const {names,uid,types} of groups){
    const checked=names.some(n=>chosen.has(n)), locked=uid!=="" && +uid<10000
    if((only&&!checked)||(scope!=="all"&&!types.has(scope)))continue
    const labels=names.map(n=>appLabels.get(n)||appAliases.get(n)||n).join(" · ")
    const aliases=names.map(n=>appAliases.get(n)).join(" ")
    const packages=names.join(" · ")
    if(!(labels+" "+aliases+" "+packages+" "+uid).toLowerCase().includes(q))continue
    count++
    const row=document.createElement("label"),text=document.createElement("span"),sub=document.createElement("small"),box=document.createElement("input")
    box.type="checkbox";box.checked=checked;box.dataset.locked=locked?"1":"0"
    text.textContent=labels
    if(labels!==packages){const line=document.createElement("small");line.textContent=packages;text.append(line)}
    const type=[types.has("system")?"系统":"",types.has("user")?"用户":""].filter(Boolean).join(" / ")
    sub.textContent=uid?`${type} · UID ${uid}${names.length>1?" · 共享":""}${locked?" · 不可代理":""}`:"未安装 · 不生效"
    text.append(sub);row.append(text,box);list.append(row)
    box.onchange=()=>{if(locked)return;for(const p of names)box.checked?chosen.add(p):chosen.delete(p);if(only)draw();else updateCount(count)}
  }
  if(!count)list.textContent="没有匹配的应用"
  updateCount(count)
}
function updateCount(n){$("count").textContent=`已选 ${chosen.size} 包 · 显示 ${n} 组`;buttons()}
function load(raw){
  const lines=raw.split(/\r?\n/);kind=lines.shift();const cut=lines.indexOf("--")
  if(!["all","allow","deny"].includes(kind)||cut<0)throw Error("无法解析应用策略")
  chosen=new Set(lines.splice(0,cut).filter(validPkg));lines.shift()
  const byUid=new Map(), missing=new Set(chosen)
  for(const s of lines){
    const [p,uid,type="user"]=s.split(" ");if(!validPkg(p)||!/^[0-9]{1,5}$/.test(uid)||!["system","user"].includes(type))continue
    if(!byUid.has(uid))byUid.set(uid,{names:[],uid,types:new Set()})
    const group=byUid.get(uid);group.names.push(p);group.types.add(type);missing.delete(p)
  }
  groups=[...byUid.values()].sort((a,b)=>(+a.uid<10000)-(+b.uid<10000)||a.names[0].localeCompare(b.names[0]))
  for(const p of missing)groups.push({uid:"",names:[p],types:new Set()})
  saved=value();draw()
}
async function refresh(){
  mode="";online=false;cnSaved=""
  const [status,current,pid]= (await run(ctl+"status")).split(" · ")
  if(!Object.prototype.hasOwnProperty.call(hints,current))throw Error("无法识别当前模式")
  mode=current;online=status==="Online"
  $("state").textContent=online?"运行中":"已停止";$("light").classList.toggle("on",online)
  $("detail").textContent=pid||"Android arm64";$("power").textContent=online?"停止":"启动"
  $("hint").textContent=hints[mode]+"。切换模式会启动或重启服务。"
  document.querySelectorAll("[data-mode]").forEach(b=>b.setAttribute("aria-pressed",b.dataset.mode===mode))
  showPage(page)
  if(mode==="tproxy"){
    const [bits,n4,n6,date]=(await run(ctl+"cn-info")).split(/\r?\n/)
    if(!/^[01]{2}$/.test(bits)||!date)throw Error("规则信息读取失败")
    cnSaved=bits;$("cn4").checked=bits[0]==="1";$("cn6").checked=bits[1]==="1"
    $("n4").textContent=`ipv4-cn-ip · ${n4} 段`;$("n6").textContent=`ipv6-cn-ip · ${n6} 段`
    $("stamp").textContent="获取时间 · "+date;$("applyCN").textContent=online?"保存并重启服务":"保存 · 下次启动生效"
  }
  try{library=JSON.parse(await run(ctl+"sub-list"));cards()}catch{ $("note").textContent="无法读取订阅库，请检查 subctl 和数据文件" }
  if(["tun","redir","tproxy"].includes(mode)){load(await run(ctl+"list-apps"));$("save").textContent=online?"保存并重启服务":"保存 · 下次启动生效"}
}
async function act(a){
  if(busy)return
  if(!["key","panel","save"].includes(a)&&mode!=="mixed"&&saved&&value()!==saved&&!confirm("放弃未保存的应用名单更改？"))return
  if(!["key","panel","cn-set"].includes(a)&&cnSaved&&flags()!==cnSaved&&!confirm("放弃未保存的绕过设置？"))return
  busy=true;buttons();$("note").textContent="处理中…"
  try {
    if(a==="key"){
      const t=$("token");t.textContent=t.textContent?"":await run(ctl+"key");setTimeout(()=>t.textContent="",20000);$("note").textContent="";return
    }
    if(a==="panel"){await run(ctl+a);$("note").textContent="";return}
    if(a==="cn-set"||a==="cn-update"){
      if(mode!=="tproxy")return
      await run(ctl+(a==="cn-set"?"cn-set "+flags():a))
    }else if(a==="save"){
      if(!["tun","redir","tproxy"].includes(mode)||!["all","deny","allow"].includes(kind)||![...chosen].every(validPkg))throw Error("应用策略无效")
      await run(ctl+"apps "+mode+" "+value())
    }else if(a!=="status"&&actions.includes(a))await run(ctl+a)
    $("note").textContent=a==="save"?"已保存应用策略":a==="cn-set"?"已保存绕过设置":a==="cn-update"?"规则已更新":""
    await refresh()
  }catch(e){$("note").textContent=e.message;if(!mode)$("state").textContent="连接失败";else if(a!=="status")await refresh().catch(()=>{})}
  finally{busy=false;buttons()}
}
document.querySelectorAll("[data-scope]").forEach(b=>b.onclick=()=>{scope=b.dataset.scope;draw()})
$("query").oninput=draw
$("selected").onclick=()=>{only=!only;$("selected").setAttribute("aria-pressed",only);draw()}
$("clear").onclick=()=>{chosen.clear();draw()}
document.querySelectorAll("[data-type]").forEach(b=>b.onclick=()=>{kind=b.dataset.type;draw()})
document.querySelectorAll("[data-mode]").forEach(b=>b.onclick=()=>{if(mode!==b.dataset.mode)act("mode "+b.dataset.mode)})
for(const id of ["restart","panel","key","save"])$(id).onclick=()=>act(id)
$("power").onclick=()=>act(online?"stop":"start")
$("refresh").onclick=()=>act("status")
if(window.ksu&&typeof ksu.exec==="function")act("status")
else{busy=true;buttons();$("state").textContent="请在 KernelSU 中打开"}