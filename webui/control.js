const ctl = "sh /data/adb/modules/concord_root/ctl.sh "
const actions = ["pause","resume","start","stop","restart","status","panel","mode tun","mode tproxy","mode redir","mode mixed"]
function run(cmd,timeout=120000) {
  return new Promise((resolve,reject)=>{
    const id="concord_"+ (++serial)
    const timer=setTimeout(()=>{delete window[id];reject(Error("操作超时，请刷新状态"))},timeout)
    window[id]=(code,out,err)=>{clearTimeout(timer);delete window[id];if(+code)reject(Error(err||out||"操作失败"));else resolve(out.trim())}
    ksu.exec(cmd,"{}",id)
  })
}

let serial=0,mode="",online=false,kind="all",only=false,busy=false,saved="",groups=[],chosen=new Set()
const $=id=>document.getElementById(id)
let paused=false, libraryReady=false
const labelMode={tun:"TUN",tproxy:"TProxy",redir:"Redir",mixed:"Mixed"}
let ipv6=null,dnsShare=null,autostart=null,recovery=null
const stack=()=>ipv6===null?"IP 版本未知":ipv6?"双栈":"仅 IPv4"
const hints={get tun(){return `推荐 · ${stack()} TCP / UDP，使用虚拟网卡`},get tproxy(){return `${stack()} TCP / UDP，可提前绕过国内 IP，需要内核支持`},redir:"仅代理 IPv4 TCP，不接管 UDP 和 IPv6",mixed:"不自动接管，在应用中手动设置 HTTP / SOCKS5 127.0.0.1:7890"}
function duration(sec){
  if(!Number.isFinite(sec)||sec<0)return "—"
  return sec<60?"不足 1 分钟":(sec>=3600?Math.floor(sec/3600)+" 小时 ":"")+Math.floor(sec%3600/60)+" 分钟"
}
function bytes(size){
  const power=Math.min(4,Math.floor(Math.log(Math.max(1,size))/Math.log(1024)))
  return +(size/1024**power).toFixed(2)+" "+["B","KiB","MiB","GiB","TiB"][power]
}
function usageInfo(add,usage){
  if(!usage)return
  const {used,total,expire}=usage
  if(Number.isFinite(used)&&used>=0){
    add("p","已用 "+bytes(used)+(total>0?" / "+bytes(total):""))
    if(total>0){
      const bar=add("progress","");bar.max=total;bar.value=Math.min(used,total);bar.setAttribute("aria-label","套餐用量")
    }
  }
  if(expire>0){
    const date=new Date(expire*1000)
    if(Number.isFinite(+date))add("p",(date<Date.now()?"已到期 · ":"到期时间 · ")+date.toLocaleDateString())
  }
}
function summary(items){
  const primary=library.items[library.active], count=items.reduce((n,i)=>n+(i.count||0),0)
  const latest=Math.max(0,...items.map(i=>Date.parse(i.updated)||0))
  $("summary").textContent=items.length?`已合并 ${items.length} 份订阅`+(count?` · ${count} 个静态节点`:""):"本地配置"
  $("recent").textContent=latest?"最近更新 · "+new Date(latest).toLocaleString():"无订阅时使用 config.yaml"
  $("dnsText").textContent=primary?(primary.settings.Override?(primary.settings.ModuleDNS?"模块默认":"已覆写"):primary.fallback?"模块默认":"遵循订阅"):"本地配置"
  $("welcome").hidden=!!items.length
  $("syncAll").hidden=!items.length
}
const validPkg=p=>/^[a-zA-Z0-9_.]+$/.test(p)
function value(){return [kind,...[...chosen].sort()].join(" ")}
let library={active:"",items:{}},editing=null
const dropKeys=["DropPolicy","DropProxy","DropFilter","DropFallback"]
const dnsKeys=["Mode","Respect","Servers","Defaults","Fallback","Direct","Range"]
const enc=o=>btoa(Array.from(new TextEncoder().encode(JSON.stringify(o)),n=>String.fromCharCode(n)).join(""))
function warnDNS(){
 const fake=online?startupDNS==="fake-ip":library.fake
 $("warnDNS").hidden=!(mode==="tproxy"&&fake&&(cnSaved[0]==="1"||(ipv6&&cnSaved[1]==="1")))
}
function cards(){
 const box=$("cards");box.replaceChildren()
 const entries=Object.entries(library.items)
 summary(Object.values(library.items))
 $("subCount").textContent=entries.length?`已合并 ${entries.length} 份订阅` : "当前使用本地配置"
 $("groupInfo").hidden=$("openGroups").hidden=!entries.length
 $("updateAll").hidden=!entries.length
 for(const [ID,item] of entries){
  const card=document.createElement("section"), primary=ID===library.active
  box.append(card)
  if(primary)card.className="active"
  const add=(tag,str)=>{const el=document.createElement(tag);el.textContent=str;card.append(el);return el}
  add("h2",item.settings.Name)
  add("small",(primary?"DNS 主来源 · ":"")+(item.settings.Override?(item.settings.ModuleDNS?"模块默认 DNS":"已开启 DNS 覆写"):item.fallback?"无 DNS · 模块默认":"遵循订阅 DNS"))
  add("p",item.host+" · "+new Date(item.updated).toLocaleString())
  if(item.count>0)add("p",item.count+" 个静态节点")
  usageInfo(add,item.usage)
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
function syncDNSFields(){
 $("dnsFields").hidden=!$("Override").checked
 $("manualDNS").hidden=$("ModuleDNS").checked
 $("moduleDNSHint").hidden=!$("ModuleDNS").checked
}
function readOpts(o){
 $("Override").checked=!!o.Override;$("ModuleDNS").checked=!!o.ModuleDNS;syncDNSFields()
 for(const k of dnsKeys)$(k).value=o[k]||""
 for(const k of dropKeys)$(k).checked=!o[k]
}
function editSub(id){
 $("advanced").open=false
 editing=id;const entry=library.items[id], o=entry?.settings||{}
 $("subTitle").textContent=id?"编辑订阅":"添加订阅";$("Name").value=o.Name||"";$("URL").value=""
 for(const key of ["UserAgent","Exclude"])$(key).value=o[key]||""
 $("remoteHost").textContent=id?entry.host+" · 地址留空则不更换":"仅 HTTPS · 最大 4 MiB"
 $("rawDNS").hidden=true;$("seeDNS").hidden=!id;readOpts(o)
 $("formSub").hidden=false;$("library").hidden=$("cards").hidden=true;window.scrollTo(0,0)
}
async function subOp(op,data){
 if(paused){$("note").textContent="请先恢复代理或停止服务，再修改订阅。";return}
 if(busy)return
 if((saved&&mode!=="mixed"&&value()!==saved)||(cnSaved&&flags()!==cnSaved)){alert("请先保存应用或绕过设置");return}
 busy=true;buttons();$("note").textContent="正在校验订阅…"
 try{
   if(op==="all"){
    $("note").textContent="正在更新全部订阅，全部通过后统一应用…"
    await run(ctl+"sub-update-all",660000)
    $("note").textContent="已更新全部订阅"
   }else{
    await run(ctl+"sub-"+op+" "+enc(data));$("note").textContent=op==="select"?"已更新 DNS 主来源，全部节点仍可用":"已保存变更"
   }
   closeSub();await refresh()
 }catch(e){$("note").textContent=e.message}finally{busy=false;buttons()}
}
$("openGroups").onclick=()=>act("panel")
$("addSub").onclick=()=>editSub("")
$("cancelSub").onclick=closeSub
$("Override").onchange=$("ModuleDNS").onchange=syncDNSFields
$("resetDNS").onclick=()=>readOpts({})
$("updateAll").onclick=()=>subOp("all")
$("seeDNS").onclick=async()=>{
 const raw=$("rawDNS");if(!raw.hidden){raw.hidden=true;raw.textContent="";return}
 const id=editing;try{const data=await run(ctl+"sub-dns "+enc({ID:id}));if(id!==editing||page!=="subs")return;raw.textContent=data==="null"?"未提供 DNS，使用模块默认":JSON.stringify(JSON.parse(data),null,2);raw.hidden=false}catch(e){$("note").textContent=e.message}
}
$("saveSub").onclick=()=>{
 const o={ID:editing,Name:$("Name").value.trim(),URL:$("URL").value.trim(),Override:$("Override").checked,ModuleDNS:$("ModuleDNS").checked}
 if(!o.Name||(!o.ID&&!o.URL)){alert("请填写名称和地址");return}
 for(const k of [...dnsKeys,"UserAgent","Exclude"])o[k]=$(k).value.trim()
 for(const k of dropKeys)o[k]=!$(k).checked
 subOp("save",o)
}
let page="home", cnSaved="", startupDNS=""
const tabs=[...document.querySelectorAll("[data-go]")]
const flags=()=>Number($("cn4").checked).toString()+(ipv6?Number($("cn6").checked):cnSaved[1]||"0")
let appEpoch=0, appReady=false, appPending=false, labelsDirty=false
const afterPaint=fn=>window.requestAnimationFrame?window.requestAnimationFrame(()=>window.requestAnimationFrame(fn)):Promise.resolve().then(fn)
function openApps(){
  if(page!=="apps"||!mode||mode==="mixed")return
  if(appReady){
    afterPaint(()=>{
      if(!appReady||page!=="apps")return
      if(labelsDirty)draw(true)
      loadLabels()
    })
    return
  }
  if(appPending)return
  const epoch=appEpoch
  appPending=true
  $("appLoading").textContent="正在读取应用列表…"
  $("appLoading").hidden=false
  afterPaint(async()=>{
    if(epoch!==appEpoch)return
    try{
      if(page!=="apps")return
      const raw=await run(ctl+"list-apps")
      if(epoch!==appEpoch||page!=="apps")return
      load(raw)
      appReady=true;$("appEditor").hidden=false;$("appLoading").hidden=true
      draw();afterPaint(()=>{if(page==="apps"&&appReady)loadLabels()})
    }catch{
      if(epoch===appEpoch)$("appLoading").textContent="应用列表读取失败，请点顶部刷新重试。"
    }finally{if(epoch===appEpoch)appPending=false}
  })
}
function showPage(next){
  for(const b of tabs)b.setAttribute("aria-current",next===b.dataset.go?"page":"false")
  for(const p of document.querySelectorAll("[data-page]"))p.hidden=p.id!==next
  $("sources").hidden=$("cn").hidden=mode!=="tproxy"
  $("appLink").hidden=!mode||mode==="mixed"
  $("manualOnly").hidden=mode!=="mixed"
  if(next!=="subs"){$("rawDNS").hidden=true;$("rawDNS").textContent=""}
  if(next!=="more"){$("token").textContent="";clearRuntime()}
  page=next;window.scrollTo(0,0)
  if(page==="apps")openApps()
}
function navigate(next){
  if(busy)return
  if(page==="subs"&&next!==page&&editing!==null){
    if(!confirm("放弃未保存的订阅编辑？"))return
    closeSub()
  }
  showPage(next)
}
for(const b of tabs)b.onclick=()=>navigate(b.dataset.go)
for(const b of document.querySelectorAll("[data-link]"))b.onclick=()=>{
  const id=b.dataset.link
  if(id==="logs"||id==="modes"){
    navigate("more")
    if(id==="logs"){if($("logs").open)tool("log");else $("logs").open=true}
  }else navigate(id)
}
$("syncAll").onclick=()=>subOp("all")
$("firstSub").onclick=()=>{navigate("subs");editSub("")}
$("pause").onclick=()=>act(paused?"resume":"pause")
function toggleSetting(id,current,action){
  const next=$(id).checked
  $(id).checked=current===true
  if(next!==current)return act(action,next)
}
async function saveServiceSwitch(id,current){
  const box=$(id),next=box.checked
  box.checked=current===true
  if(busy||current===null||next===current)return
  busy=true;buttons();$(id+"State").textContent="正在保存…"
  try{
    await run(ctl+id+"-set "+String(next))
    const value=readSetting(id,String(next))
    if(id==="recovery")recovery=value;else autostart=value
  }catch{
    $(id+"State").textContent="保存失败，请刷新后重试"
  }finally{busy=false;buttons()}
}
$("autostart").onchange=()=>saveServiceSwitch("autostart",autostart)
$("recovery").onchange=()=>saveServiceSwitch("recovery",recovery)
$("ipv6").onchange=()=>toggleSetting("ipv6",ipv6,"ipv6-set")
$("dnsShare").onchange=()=>toggleSetting("dnsShare",dnsShare,"dns-share-set")
let runtimeLines=[],runtimeEpoch=0
function filterRuntime(){
  const part=$("runtimeSection").value,query=$("runtimeQuery").value.trim().toLowerCase()
  const yaml=$("runtimeYaml"),result=[]
  let section=""
  for(let i=0;i<runtimeLines.length;i++){
    const line=runtimeLines[i]
    if(line && !/^\s/.test(line))section=line.split(":",1)[0]
    if(part && part!==section)continue
    if(!query)result.push(line)
    else if(line.toLowerCase().includes(query))result.push(`${i+1} │ ${line}`)
  }
  $("runtimeCount").textContent=query?`匹配 ${result.length} 行 · 左侧为原行号`:`${result.length} / ${runtimeLines.length} 行`
  yaml.textContent=result.join("\n");yaml.hidden=!result.length;yaml.scrollTop=0
}
$("runtimeSection").onchange=filterRuntime
$("runtimeQuery").oninput=filterRuntime
function clearRuntime(){
  runtimeEpoch++;runtimeLines=[]
  $("runtimeTools").hidden=true;$("runtimeQuery").value="";$("runtimeCount").textContent=""
  $("runtimeSection").replaceChildren();$("runtimeSection").value=""
  $("runtimeYaml").textContent="";$("runtimeYaml").hidden=true
  $("runtimeState").textContent="";$("hideRuntime").hidden=true
  $("readRuntime").textContent="查看运行配置"
}
$("hideRuntime").onclick=clearRuntime
$("readRuntime").onclick=async()=>{
  if(busy)return
  busy=true;buttons();clearRuntime()
  const state=$("runtimeState"),epoch=runtimeEpoch
  state.textContent="正在读取当前核心配置…"
  try{
    const text=await run(ctl+"runtime-config")
    if(epoch!==runtimeEpoch)return
    if(text==="offline"){state.textContent="核心未运行，没有可查看的运行配置。";return}
    const [header,...lines]=text.split(/\r?\n/)
    const [status,active,pid,policy,scope]=header.split(" ")
    if(!/^(online|paused) (tun|tproxy|redir|mixed) \d+ (all|deny|allow|unknown) (apps|shared|none|unknown)$/.test(header)||!lines.length)throw Error()
    const apps={all:"全部应用",deny:"黑名单",allow:"白名单",unknown:"应用范围未知"}
    const dns={shared:"共享系统 DNS",apps:"仅应用 DNS",none:"未安装 DNS 规则",unknown:"DNS 范围未知"}
    const route=active==="mixed"?"仅手动代理":apps[policy]+(status==="paused"||active==="redir"?"":" · "+dns[scope])
    state.textContent=`${labelMode[active]} · PID ${pid} · ${status==="paused"?"已暂停接管":"核心运行中"} · ${route}`
    runtimeLines=lines
    const sections=new Set([""])
    for(const line of lines){
      const match=/^([a-zA-Z0-9_-]+):/.exec(line)
      if(match)sections.add(match[1])
    }
    for(const key of sections){
      const opt=document.createElement("option");opt.value=key;opt.textContent=key||"全部字段"
      $("runtimeSection").append(opt)
    }
    $("runtimeTools").hidden=false;filterRuntime()
    $("readRuntime").textContent="刷新配置";$("hideRuntime").hidden=false
  }catch{if(epoch===runtimeEpoch)state.textContent="无法读取运行配置，请等待服务切换完成后重试。"}
  finally{busy=false;buttons()}
}
$("refreshNet").onclick=async()=>{
  if(busy)return
  busy=true;buttons()
  const info=$("netInfo")
  info.textContent="正在读取…"
  try{info.textContent=await run(ctl+"net-info")||"未返回检测结果，请刷新重试"}
  catch{info.textContent="读取失败，无法确认内核扩展与 DNS 状态，请刷新重试"}
  finally{busy=false;buttons()}
}
for(const id of ["cn4","cn6"])$(id).onchange=buttons
$("applyCN").onclick=()=>act("cn-set")
$("updateCN").onclick=()=>act("cn-update")
showPage(page)
function buttons(){
  const readyCN=mode==="tproxy"&&!!cnSaved
  document.querySelectorAll("button,input,textarea,select").forEach(b=>{
    const disabled=busy||b.dataset.locked==="1"
    if(b.disabled!==disabled)b.disabled=disabled
  })
  $("syncAll").disabled=$("updateAll").disabled=$("addSub").disabled=$("saveSub").disabled=busy||!libraryReady
  $("autostart").disabled=busy||autostart===null
  $("recovery").disabled=busy||recovery===null
  $("ipv6").disabled=busy||!mode||online||paused||ipv6===null
  $("dnsShare").disabled=busy||!mode||online||paused||dnsShare===null
  $("cn4").disabled=busy||paused||!readyCN
  $("cn6").disabled=busy||paused||!readyCN||!ipv6
  $("applyCN").disabled=busy||!readyCN||flags()===cnSaved
  $("updateCN").disabled=busy||!readyCN||flags()!==cnSaved
  $("save").disabled=busy||!appReady||saved===value()||(kind==="allow"&&!groups.some(g=>+g.uid>=10000&&g.names.some(p=>chosen.has(p))))
  $("openGroups").disabled=$("panel").disabled=busy||!online
  $("restart").disabled=busy||!online||paused
  $("power").disabled=busy||!mode
  $("pause").disabled=busy||!online
  $("key").disabled=busy||!mode
  coreGuard()
  tuneGuard()
  $("firstSub").disabled=busy||!libraryReady
  if(paused){
    for(const id of ["save","applyCN","updateCN","saveSub","syncAll","updateAll"])$(id).disabled=true
    document.querySelectorAll("[data-mode]").forEach(b=>b.disabled=true)
  }
}
// Fetch labels once on demand. Only package IDs from the catalog can be saved.

const appLabels=new Map()
let loadingLabels=false, labelsAttempted=false
async function loadLabels(){
  queueIcons()
  if(loadingLabels||labelsAttempted)return
  labelsAttempted=true
  loadingLabels=true
  try{
    const raw=await run(ctl+"app-labels")
    for(const line of raw.split(/\r?\n/)){
      const [pkg,label]=line.split("\t")
      if(validPkg(pkg)&&label)appLabels.set(pkg,label)
    }
  }catch{ /* Keep the catalog usable on ROMs that restrict app_process. */ }
  finally{loadingLabels=false}
  labelsDirty=true
  if(page==="apps"&&appReady)draw(true)
}
const appAliases=new Map(Object.entries({
  "com.tencent.mm":"微信","com.tencent.mobileqq":"QQ","com.eg.android.AlipayGphone":"支付宝",
  "com.android.chrome":"Chrome","org.mozilla.firefox":"Firefox","com.android.settings":"设置",
  "com.android.systemui":"系统界面","com.google.android.gms":"Google Play 服务",
  "com.android.vending":"Google Play 商店","com.google.android.youtube":"YouTube",
  "org.telegram.messenger":"Telegram","com.taobao.taobao":"淘宝","com.jingdong.app.mall":"京东",
  "tv.danmaku.bili":"哔哩哔哩","com.ss.android.ugc.aweme":"抖音","com.xingin.xhs":"小红书"
}))
// Only request icons near the viewport, after scrolling settles. One batch in flight.
const appIcons=new Map()
let iconTimer, fetchingIcons=false, iconsUnavailable=false
function showIcon(slot){
  const data=appIcons.get(slot.dataset.pkg)
  if(!data||slot.firstElementChild)return
  const img=document.createElement("img")
  img.alt="";img.src="data:image/png;base64,"+data
  slot.replaceChildren(img)
}
function queueIcons(){
  clearTimeout(iconTimer)
  if(page==="apps"&&!fetchingIcons&&!iconsUnavailable)iconTimer=setTimeout(fetchIcons,180)
}
async function fetchIcons(){
  if(page!=="apps"||loadingLabels||fetchingIcons||iconsUnavailable)return
  const list=$("list"), bounds=list.getBoundingClientRect()
  if(!bounds.height||bounds.top>=window.innerHeight||bounds.bottom<=0)return
  const batch=[]
  for(const slot of list.querySelectorAll(".app-icon[data-pkg]")){
    const pkg=slot.dataset.pkg
    if(appIcons.has(pkg))continue
    const rect=slot.getBoundingClientRect()
    if(rect.bottom<bounds.top-360)continue
    if(rect.top>bounds.bottom+360)break
    if(validPkg(pkg)&&!batch.includes(pkg))batch.push(pkg)
    if(batch.length===24)break
  }
  if(!batch.length)return
  fetchingIcons=true
  try{
    const raw=await run(ctl+"app-icons "+batch.join(" "))
    if(!raw)iconsUnavailable=true
    for(const pkg of batch)appIcons.set(pkg,"")
    for(const line of raw.split(/\r?\n/)){
      const [pkg,data]=line.split("\t")
      if(batch.includes(pkg)&&data&&data.length<=32768&&/^iVBORw0KGgo[A-Za-z0-9+/]+=*$/.test(data))appIcons.set(pkg,data)
    }
    $("list").querySelectorAll(".app-icon[data-pkg]").forEach(showIcon)
  }catch{iconsUnavailable=true} // Do not repeatedly launch a blocked helper.
  finally{fetchingIcons=false;queueIcons()}
}
$("list").addEventListener("scroll",queueIcons,{passive:true})
window.addEventListener("scroll",queueIcons,{passive:true})
window.addEventListener("resize",queueIcons)
let scope="user", firstSelected=true, matches=[]
const isChosen=g=>g.names.some(n=>chosen.has(n))
const isLocked=g=>g.uid!==""&&+g.uid<10000
function setGroup(group,checked){
  if(isLocked(group))return
  for(const pkg of group.names)checked?chosen.add(pkg):chosen.delete(pkg)
}
$("firstSelected").onclick=()=>{
  firstSelected=!firstSelected
  $("firstSelected").setAttribute("aria-pressed",firstSelected)
  draw()
}
for(const id of ["selectMatches","invertMatches","dropMatches"]){
  $(id).onclick=()=>{
    if(busy)return
    for(const group of matches)setGroup(group,id==="selectMatches"||(id==="invertMatches"&&!isChosen(group)))
    draw()
  }
}
const batchSize=32
let rendered=0
function appendRows(limit=rendered+batchSize){
  const list=$("list"), fragment=document.createDocumentFragment()
  for(;rendered<Math.min(limit,matches.length);rendered++){
    const group=matches[rendered]
    const {names,uid,types,labels,packages}=group,checked=isChosen(group),locked=isLocked(group)
    if(group.row){
      group.box.checked=checked;group.box.disabled=busy||locked
      showIcon(group.slot);fragment.append(group.row);continue
    }
    const row=document.createElement("label"),text=document.createElement("span"),sub=document.createElement("small"),box=document.createElement("input")
    box.disabled=busy||locked;box.type="checkbox";box.checked=checked;box.dataset.locked=locked?"1":"0"
    text.textContent=labels
    if(labels!==packages){const line=document.createElement("small");line.textContent=packages;text.append(line)}
    const type=[types.has("system")?"系统":"",types.has("user")?"用户":""].filter(Boolean).join(" / ")
    sub.textContent=uid?`${type} · UID ${uid}${names.length>1?" · 共享":""}${locked?" · 不可代理":""}`:"已卸载或未找到 · 不生效"
    const slot=document.createElement("span")
    slot.className="app-icon";slot.setAttribute("aria-hidden","true")
    slot.textContent=Array.from(labels)[0].toUpperCase()
    if(uid){slot.dataset.pkg=names[0];showIcon(slot)}
    text.append(sub);row.append(slot,text,box);fragment.append(row)
    box.onchange=()=>{setGroup(group,box.checked);draw(true)}
    group.row=row;group.box=box;group.slot=slot
  }
  list.append(fragment)
  queueIcons()
}
function moreRows(){
  const list=$("list")
  if(page==="apps"&&appReady&&rendered<matches.length&&list.scrollTop+list.clientHeight+400>=list.scrollHeight)appendRows()
}
$("list").addEventListener("scroll",moreRows,{passive:true})
function draw(keepScroll=false){
  if(!appReady)return
  $("help").textContent=({all:"接管全部普通应用。可预选名单，切换黑白名单后生效。",deny:"选中的应用绕过代理，其余接管。",allow:"只接管选中的应用，至少选择一个可代理应用。"})[kind]+" 共享 UID 同时生效，UID 低于 10000 的系统服务仅展示。"
  document.querySelectorAll("[data-type]").forEach(b=>b.setAttribute("aria-pressed",b.dataset.type===kind))
  document.querySelectorAll("[data-scope]").forEach(b=>b.setAttribute("aria-pressed",b.dataset.scope===scope))
  const list=$("list"), q=$("query").value.trim().toLowerCase()
  const top=keepScroll===true?list.scrollTop:0
  const selected=[],rest=[]
  for(const g of groups){
    if(!g.search||labelsDirty){
      g.row=g.box=null
      g.packages=g.names.join(" · ")
      g.labels=g.names.map(n=>appLabels.get(n)||appAliases.get(n)||n).join(" · ")
      g.search=[g.labels,g.packages,g.uid,...g.names.map(n=>appAliases.get(n))].join(" ").toLowerCase()
    }
    if(scope!=="all"&&!g.types.has(scope)||q&&!g.search.includes(q))continue
    const checked=isChosen(g)
    if(only&&!checked)continue
    if(firstSelected&&checked)selected.push(g);else rest.push(g)
  }
  labelsDirty=false;matches=selected.concat(rest)
  const limit=keepScroll===true?Math.max(rendered,batchSize):batchSize
  list.replaceChildren();rendered=0
  appendRows(limit)
  if(!matches.length)list.textContent=scope==="missing"&&!q?"名单中没有已卸载的应用":"没有匹配的应用"
  list.scrollTop=top
  const editable=matches.filter(g=>!isLocked(g))
  $("selectMatches").dataset.locked=editable.some(g=>!isChosen(g))?"0":"1"
  $("invertMatches").dataset.locked=editable.length?"0":"1"
  $("dropMatches").dataset.locked=editable.some(isChosen)?"0":"1"
  $("clear").dataset.locked=chosen.size?"0":"1"
  updateCount(matches.length)
  queueIcons()
}
function updateCount(n){
  const missing=groups.filter(g=>!g.uid&&isChosen(g)).length
  $("count").textContent=`共选 ${chosen.size} 包 · 显示 ${n} 组${missing?` · 已卸载 ${missing} 包`:""}`
  buttons()
}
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
  for(const p of missing)groups.push({uid:"",names:[p],types:new Set(["missing"])})
  saved=value()
}
const memHints={
  inherit:"使用生效配置中的内存保护参数。出厂配置默认关闭。",
  off:"即使本地配置启用了保护，也强制关闭。",
  gentle:"内存紧张时回收可释放的缓存，不主动断开连接。",
  active:"内存紧张时可能断开连接、重置会话及 DNS。建议先试温和保护。"
}
const tuneKeys={limit:"memLimit",margin:"memMargin",interval:"smartInterval",tolerance:"smartTolerance"}
let tuneSaved=null
let installedCore=null,installedTun=false,coreCandidate=null
const coreRepo="fallenleave0620/Concord-for-Android"
function coreGuard(){
  const locked=!mode||online||paused
  $("coreGuard").textContent=locked?"请先到概览停止服务再安装或恢复，暂停接管不等于停止。":"安装或恢复后，到概览启动服务生效。"
  $("coreInstall").disabled=busy||locked||!coreCandidate
  $("coreReset").disabled=busy||locked||!installedCore
  $("coreCurrent").textContent=installedCore===null?"未读取本地状态":installedCore?`已安装：${installedCore}${installedTun?"（支持 Root TUN）":mode==="tun"?"（旧版无 TUN 补丁，当前使用内置核心）":""}`:"使用内置核心"
}
async function coreAction(action){
  if(busy)return
  const install=action==="install",reset=action==="reset",check=action==="check"
  if((install||reset)&&(!mode||online||paused))return
  const candidate=coreCandidate
  if(install&&(!candidate||!confirm(`从 GitHub ${coreRepo} 下载 concord-android-arm64？\n${candidate.tag} · ${bytes(candidate.size)}\nSHA-256：${candidate.sha256}\n该程序将以 Root 权限运行。仅在信任来源时确认安装。`)))return
  if(reset&&(!installedCore||!confirm("移除自编译核心并恢复内置核心？")))return
  const msg=$("coreMessage")
  busy=true;buttons()
  msg.textContent=check?"正在检查正式版…":install?"正在下载、校验并安装…":reset?"正在恢复内置核心…":"读取中…"
  coreCandidate=null
  $("coreCandidate").hidden=$("coreInstall").hidden=true
  try{
    // Allow for metadata (20s), asset download (180s) and local verification.
    if(install)await run(ctl+`core-install ${candidate.tag} ${candidate.sha256}`,300000)
    if(reset)await run(ctl+"core-reset")
    installedCore=null
    const data=JSON.parse(await run(ctl+(check?"core-check":"core-status")))
    if(typeof data.installed!=="string")throw Error("核心状态无效")
    installedCore=data.installed
    installedTun=data.tun===true
    if(check){
      const {tag,sha256,size}=data
      // Only pass strictly validated release identifiers to the Root shell bridge.
      if(typeof tag!=="string"||!/^android-arm64-v[0-9]+\.[0-9]+\.[0-9]+(?:[+.-][0-9A-Za-z.-]+)?$/.test(tag)||
         typeof sha256!=="string"||!/^[a-f0-9]{64}$/.test(sha256)||!Number.isSafeInteger(size)||size<=0)throw Error("正式版信息无效")
      if(data.bundled===sha256){
        msg.textContent=installedCore?"最新正式版与内置核心相同，可停服后恢复内置":"内置核心已是最新正式版"
        return
      }
      coreCandidate={tag,sha256,size}
      $("coreCandidate").textContent=`最新正式版：${tag} · ${bytes(size)}\nSHA-256：${sha256}`
      $("coreInstall").textContent=installedCore===tag?"重新安装":"下载并安装"
      $("coreCandidate").hidden=$("coreInstall").hidden=false
    }
    msg.textContent=install?"安装完成":reset?"已恢复内置核心":check&&installedCore===data.tag?"已安装此版本":""
  }catch(e){msg.textContent=e.message}
  finally{busy=false;buttons()}
}
$("coreDetails").ontoggle=()=>{if($("coreDetails").open)coreAction("status")}
$("coreCheck").onclick=()=>coreAction("check")
$("coreInstall").onclick=()=>coreAction("install")
$("coreReset").onclick=()=>coreAction("reset")

function tuneFields(){
  const chosenMode=$("memMode").value
  $("thresholds").hidden=!["gentle","active"].includes(chosenMode)
  $("memHint").textContent=memHints[chosenMode]||""
  $("tuneMessage").textContent=""
}
function tuneGuard(){
  const locked=!mode||online||paused
  $("tuneGuard").textContent=locked?"请先到概览停止核心，暂停代理仍在运行。":"保存后到概览启动服务生效。"
  $("tuneSave").disabled=busy||locked||!tuneSaved
}
function validateTune(o){
  if(!Object.prototype.hasOwnProperty.call(memHints,o.mode))throw Error("请选择有效的内存保护模式")
  const valid=(n,min,max)=>Number.isInteger(n)&&n>=min&&n<=max
  if(![o.limit,o.margin].every(n=>n===0||valid(n,64,4096)))throw Error("内存参数应为 0 或 64–4096 之间的整数（MiB）")
  if(o.limit>0&&o.margin*4>=o.limit)throw Error("固定阈值下，安全余量必须小于进程阈值的 1/4，或设为 0 使用默认值")
  if(!valid(o.interval,30,3600))throw Error("测速间隔应为 30–3600 之间的整数（秒）")
  if(!valid(o.tolerance,0,2000))throw Error("切换容差应为 0–2000 之间的整数（毫秒）")
}
function currentTune(){
  const o={mode:$("memMode").value}
  for(const [key,id] of Object.entries(tuneKeys)){
    const v=$(id).value
    o[key]=/^\d+$/.test(v)?Number(v):NaN
  }
  if($("thresholds").hidden)o.limit=o.margin=0
  return o
}
async function tune(save){
  if(busy)return
  if(save&&(!mode||online||paused||!tuneSaved))return
  const msg=$("tuneMessage")
  if(!save&&tuneSaved&&!confirm("重新读取将放弃尚未保存的参数，继续？"))return
  busy=true;buttons();msg.textContent=save?"正在保存…":"正在读取…"
  try{
    if(save){
      const o=currentTune();validateTune(o)
      if(o.mode==="active"&&!confirm("主动保护在内存紧张时可能断开连接、重置会话及 DNS。确认启用？")){msg.textContent="已取消，未保存";return}
      await run(ctl+"tune-set "+enc(o))
      tuneSaved=o;msg.textContent="参数已保存，请到概览启动服务。"
    }else{
      const o=JSON.parse(await run(ctl+"tune-get"));validateTune(o)
      $("memMode").value=o.mode
      for(const [key,id] of Object.entries(tuneKeys))$(id).value=String(o[key])
      tuneSaved=o;tuneFields();$("tuneFields").hidden=false
    }
  }catch(e){msg.textContent=save?"保存失败："+e.message:"参数读取失败，请检查模块设置后重新读取。"}
  finally{busy=false;buttons()}
}
async function pressureRead(){
  if(busy)return
  busy=true;buttons();$("pressureData").hidden=true
  const msg=$("pressureMessage");msg.textContent="正在读取…"
  try{
    const p=JSON.parse(await run(ctl+"pressure"))
    const known=n=>Number.isSafeInteger(n)&&n>=0
    const size=n=>known(n)?bytes(n*1024):"—"
    $("memRss").textContent=size(p.rss);$("memPeak").textContent=size(p.peak)
    $("memAvailable").textContent=size(p.available);$("memUptime").textContent=duration(p.uptime)
    const counts=[["压力升高",p.armed],["温和保护",p.gentle],["主动保护",p.active],["压力缓解",p.eased]]
    $("pressureCounts").textContent=counts.map(([name,n])=>name+"："+(known(n)?n+" 次":"—")).join(" · ")
    $("pressureEvents").textContent=Array.isArray(p.events)&&p.events.length?p.events.join("\n"):"未读取到压力事件"
    msg.textContent="更新于 "+new Date().toLocaleTimeString()+" · — 表示不可用";$("pressureData").hidden=false
  }catch{msg.textContent="无法读取内存统计，请稍后重试。"}
  finally{busy=false;buttons()}
}
$("memMode").onchange=tuneFields
for(const id of Object.values(tuneKeys))$(id).oninput=tuneFields
$("tuneSave").onclick=()=>tune(true)
$("tuneReload").onclick=()=>tune(false)
$("pressureRead").onclick=pressureRead
$("tuning").ontoggle=()=>{if($("tuning").open&&!tuneSaved)tune(false)}
$("pressure").ontoggle=()=>{if($("pressure").open)pressureRead()}

let reportText="",logSource=""
const logNames={core:"最近运行",previous:"上次运行",boot:"启动与守护",check:"配置校验",upgrade:"升级"}
function filterReport(){
  const q=$("filter").value.trim().toLowerCase()
  const category=logSource?$("logCategory").value:""
  const lines=reportText.split("\n").filter(line=>{
    if(!line.toLowerCase().includes(q))return false
    if(category==="issues")return /\[(错误|警告)\]/.test(line)
    if(category==="route")return line.includes(" → ")
    if(category==="dns")return line.includes("DNS")||line.includes(":53 ·")
    return true
  })
  $("report").textContent=lines.join("\n")||"没有符合条件的记录"
  $("report").scrollTop=0
}
$("logCategory").onchange=filterReport
$("filter").oninput=filterReport
$("copy").onclick=async()=>{
  try{
    await navigator.clipboard.writeText($("report").textContent)
    $("note").textContent="已复制"
  }catch{
    const range=document.createRange();range.selectNodeContents($("report"))
    const selection=window.getSelection();selection.removeAllRanges();selection.addRange(range)
    $("note").textContent="请长按选中内容复制"
  }
}
function report(title,text,source="",summary=""){
  if(!source||source!==logSource||!summary){$("filter").value="";$("logCategory").value=""}
  logSource=source;$("logSummary").textContent=summary
  $("logCategory").hidden=!summary
  reportText=text||"暂无记录";filterReport()
  $("reportTitle").textContent=title;$("results").hidden=false
  $("results").scrollIntoView({block:"nearest"})
}
const backupID=/^[0-9]{8}T[0-9]{6}-[0-9]{9}Z-[0-9]+$/
function backupLabel(id){
  const iso=id.replace(/^([0-9]{4})([0-9]{2})([0-9]{2})T([0-9]{2})([0-9]{2})([0-9]{2})-.*$/,"$1-$2-$3T$4:$5:$6Z")
  const date=new Date(iso)
  return Number.isFinite(+date)?date.toLocaleString()+" · "+id.slice(16,19):id
}
async function versions(){
  const box=$("versions");box.replaceChildren()
  const ids=(await run(ctl+"backups")).split(/\r?\n/).filter(id=>backupID.test(id))
  if(!ids.length)box.textContent="尚无手动备份"
  for(const id of ids){
    const b=document.createElement("button");b.textContent="恢复 · "+backupLabel(id)
    b.onclick=()=>tool("restore",id);box.append(b)
  }
}
async function tool(action,id){
  if(busy)return
  if(action==="restore"){
    if(!backupID.test(id)||!id)return
    if(online){$("note").textContent="请先在概览停止核心，再恢复备份";return}
    if(!confirm("备份："+backupLabel(id)+"。将恢复设置、本地配置和订阅，并放弃未保存的编辑。当前配置会先备份。继续？"))return
  }
  busy=true;buttons();$("note").textContent="处理中…"
  try{
    let message=""
    switch(action){
      case "backup":await run(ctl+"backup");message="已备份到本机";await versions();break
      case "backups":await versions();break
      case "restore":
        await run(ctl+"restore "+id);closeSub()
        tuneSaved=null;$("tuneFields").hidden=true;$("tuning").open=false;$("tuneMessage").textContent=""
        await refresh();await versions()
        message="已恢复。请检查配置，再启动服务。";break
      case "check":await run(ctl+"check");message="配置校验通过，未重启服务";break
      case "smoke-check":showPage("more");report("接管自检",await run(ctl+"smoke-check"));break
      case "diagnose":showPage("more");report("本机诊断",await run(ctl+"diagnose"));break
      case "log":{
        const type=$("logType").value
        if(!Object.prototype.hasOwnProperty.call(logNames,type))return
        const text=await run(ctl+"log "+type)
        const lines=text.split("\n"), summary=text.startsWith("窗口 ")?lines.shift():""
        const stamp=new Date().toLocaleTimeString()
        report(`${logNames[type]} · 读取于 ${stamp}`,lines.join("\n"),type,summary);break
      }
    }
    $("note").textContent=message
  }catch(e){
    $("note").textContent=action==="log"?"日志读取失败，请重试。":action==="check"?"校验失败，请检查配置或查看配置校验日志。":e.message
    if(action==="log"||action==="diagnose"||action==="smoke-check")$("results").hidden=true
  }finally{busy=false;buttons()}
}
for(const b of document.querySelectorAll("[data-tool]"))b.onclick=()=>tool(b.dataset.tool)
$("logType").onchange=()=>tool("log")
$("logs").ontoggle=()=>{
  if($("logs").open)return tool("log")
  if(logSource)$("results").hidden=true
}
function readSetting(id,setting){
  const value=setting==="true"?true:setting==="false"?false:null
  $(id).checked=value===true
  $(id+"State").textContent=value===null?"读取失败，请刷新后重试":(value?"已开启":"已关闭")+(id==="autostart"?" · 下次开机生效":id==="recovery"?"":online?" · 请先停止核心再修改":" · 切换即保存，下次启动生效")
  return value
}
async function refresh(){
  clearRuntime()
  mode="";online=false;cnSaved="";ipv6=dnsShare=autostart=recovery=null
  $("recoveryState").textContent="状态未知"
  $("recoveryRecord").textContent=""
  $("autostartState").textContent="状态未知"
  $("netInfo").textContent="点击刷新查看本机检测结果"
  $("dnsShareState").textContent="状态未知"
  const [status,current,pid,mark]=(await run(ctl+"status")).split(" · ")
  if(!["Online","Offline"].includes(status)||!Object.prototype.hasOwnProperty.call(hints,current))throw Error("无法识别当前模式")
  mode=current;online=status==="Online";paused=online&&mark==="Paused"
  appEpoch++;appReady=appPending=false;saved="";chosen.clear();groups=[];matches=[]
  $("list").replaceChildren();$("appEditor").hidden=$("appLoading").hidden=true
  const dnsTask=online?run(ctl+"dns-mode").catch(()=>"unknown"):""
  const recoveryTask=run(ctl+"recovery-get").catch(()=>"")
  const summaryTask=run(ctl+"network-summary").catch(()=>"")
  const libraryTask=run(ctl+"sub-list").catch(()=>"")
  const statsTask=online?run(ctl+"metrics").catch(()=>"-1 -1"):null
  const [v6,share,policy,count,boot]=(await summaryTask).split(/\s+/)
  startupDNS=await dnsTask
  const dnsLabel=new Map([["fake-ip","Fake-IP（虚拟 IP）"],["redir-host","Redir-Host（真实 IP）"],["off","未启用"],["default","核心默认"]])
  $("dnsMode").textContent=online?"启动 DNS："+(dnsLabel.get(startupDNS)||"未知")+(paused?" · 已暂停接管":""):"未启动，暂无运行模式"
  autostart=readSetting("autostart",boot)
  const [enabled,record]=(await recoveryTask).split(/\r?\n/)
  recovery=readSetting("recovery",enabled)
  $("recoveryRecord").textContent=recovery===null?"":record?"最近恢复记录："+record:"暂无恢复记录"
  ipv6=readSetting("ipv6",v6);dnsShare=readSetting("dnsShare",share)
  $("policyText").textContent=["allow","deny","all"].includes(policy)?(policy==="all"?"全部应用 ›":(policy==="deny"?"黑名单":"白名单")+" · "+count+" 包 ›"):"读取失败"
  $("save").textContent=online?"保存并重启服务":"保存 · 下次启动生效"
  $("state").textContent=paused?"已暂停接管":online?"核心运行中":"核心已停止"
  $("light").classList.toggle("on",online);$("light").classList.toggle("paused",paused)
  $("detail").textContent=[labelMode[mode],pid].filter(Boolean).join(" · ")
  $("modeText").textContent=labelMode[mode]+" ›"
  $("routeInfo").textContent=paused?"不再自动接管。手动代理仍可用，恢复或停止后可修改设置。":!online?"启动前请关闭其他 VPN 和透明代理。":mode==="mixed"?hints.mixed:"自动接管 · "+hints[mode]
  $("power").textContent=online?"停止":"启动"
  $("power").classList.toggle("primary",!online)
  $("pause").hidden=!online||mode==="mixed";$("pause").textContent=paused?"恢复代理":"暂停代理"
  $("stats").hidden=!online;$("memory").textContent=$("uptime").textContent="—"
  if(online){
    const [sec,rss]=(await statsTask).split(/\s+/).map(Number)
    $("uptime").textContent=duration(sec);$("memory").textContent=rss>0?bytes(rss*1024):"—"
  }
  $("hint").textContent=hints[mode]+"。切换模式会启动或重启服务。"
  document.querySelectorAll("[data-mode]").forEach(b=>b.setAttribute("aria-pressed",b.dataset.mode===mode))
  showPage(page)
  if(mode==="tproxy"){
    const [bits,n4,n6,date]=(await run(ctl+"cn-info")).split(/\r?\n/)
    if(!/^[01]{2}$/.test(bits)||!date)throw Error("规则信息读取失败")
    cnSaved=bits;$("cn4").checked=bits[0]==="1";$("cn6").checked=bits[1]==="1"
    $("n4").textContent=`ipv4-cn-ip · ${n4} 段`;$("n6").textContent=`ipv6-cn-ip · ${n6} 段`+(ipv6?"":" · 保留选择，仅开启 IPv6 时生效")
    $("stamp").textContent="获取时间 · "+date;$("applyCN").textContent=online?"保存并重启服务":"保存 · 下次启动生效"
  }
  libraryReady=false
  try{library=JSON.parse(await libraryTask);cards();libraryReady=true}catch{
    $("cards").replaceChildren();$("welcome").hidden=$("syncAll").hidden=true
    $("summary").textContent=$("subCount").textContent="订阅库读取失败";$("recent").textContent="";$("dnsText").textContent="—"; $("note").textContent="无法读取订阅库，请检查 subctl 和数据文件" }

}
async function act(a,next){
  const setting=a==="ipv6-set"?"IPv6":a==="dns-share-set"?"共享系统 DNS":""
  if(setting&&(!mode||online||paused||(a==="ipv6-set"?ipv6:dnsShare)===null||typeof next!=="boolean"))return
  if(busy)return
  if(paused&&!["resume","panel","key","stop","status"].includes(a)){$("note").textContent="已暂停接管，请先恢复代理或停止服务。";return}
  if(!["key","panel","save"].includes(a)&&mode!=="mixed"&&saved&&value()!==saved&&!confirm("放弃未保存的应用名单更改？"))return
  if(!["key","panel","cn-set"].includes(a)&&cnSaved&&flags()!==cnSaved&&!confirm("放弃未保存的绕过设置？"))return
  busy=true;buttons();$("note").textContent="处理中…"
  try {
    if(a==="key"){
      const t=$("token");t.textContent=t.textContent?"":await run(ctl+"key");setTimeout(()=>t.textContent="",20000);$("note").textContent="";return
    }
    if(a==="panel"){await run(ctl+a);$("note").textContent="";return}
    if(setting){
      await run(ctl+a+" "+(next?"true":"false"))
    }else if(a==="cn-set"||a==="cn-update"){
      if(mode!=="tproxy")return
      await run(ctl+(a==="cn-set"?"cn-set "+flags():a))
    }else if(a==="save"){
      if(!["tun","redir","tproxy"].includes(mode)||!["all","deny","allow"].includes(kind)||![...chosen].every(validPkg))throw Error("应用策略无效")
      await run(ctl+"apps "+mode+" "+value())
    }else if(a!=="status"&&actions.includes(a))await run(ctl+a)
    $("note").textContent=setting?`已保存 ${setting} 设置，下次启动生效`:a==="save"?"已保存应用策略":a==="cn-set"?"已保存绕过设置":a==="cn-update"?"规则已更新":""
    await refresh()
  }catch(e){$("note").textContent=e.message;if(!mode)$("state").textContent="连接失败，请到更多查看诊断";else if(a!=="status")await refresh().catch(()=>{})}
  finally{busy=false;buttons()}
}
document.querySelectorAll("[data-scope]").forEach(b=>b.onclick=()=>{scope=b.dataset.scope;draw()})
$("query").oninput=()=>draw()
$("selected").onclick=()=>{only=!only;$("selected").setAttribute("aria-pressed",only);draw()}
$("clear").onclick=()=>{if(confirm("清空所有已选应用，包括当前筛选之外的应用？")){chosen.clear();draw()}}
document.querySelectorAll("[data-type]").forEach(b=>b.onclick=()=>{kind=b.dataset.type;draw()})
document.querySelectorAll("[data-mode]").forEach(b=>b.onclick=()=>{if(mode!==b.dataset.mode)act("mode "+b.dataset.mode)})
for(const id of ["restart","panel","key","save"])$(id).onclick=()=>act(id)
$("power").onclick=()=>act(online?"stop":"start")
$("refresh").onclick=()=>act("status")
if(window.ksu&&typeof ksu.exec==="function")act("status")
else{busy=true;buttons();$("state").textContent="请在 KernelSU 中打开"}
