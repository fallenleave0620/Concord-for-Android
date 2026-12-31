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
function buttons(){
  document.querySelectorAll("button,input").forEach(b=>b.disabled=busy)
  $("save").disabled=busy||saved===value()||(kind==="allow"&&!groups.some(g=>g.uid&&g.names.some(p=>chosen.has(p))))
  $("panel").disabled=$("restart").disabled=busy||!online
  $("power").disabled=busy||!mode
}
function draw(){
  $("editor").hidden=kind==="all"
  $("help").textContent=({all:"接管主用户普通应用。已选名单保留，但不生效。",deny:"选中的应用绕过代理，其余接管。",allow:"只接管选中的应用，至少选择一个已安装应用。"})[kind]+" 三种接管方式共用名单，共享 UID 的应用同时生效。"
  document.querySelectorAll("[data-type]").forEach(b=>b.setAttribute("aria-pressed",b.dataset.type===kind))
  const list=$("list"), q=$("query").value.trim().toLowerCase()
  list.replaceChildren(); let count=0
  for(const {names,uid} of groups){
    const checked=names.some(n=>chosen.has(n))
    if((only&&!checked)||!(names.join(" ")+" "+uid).toLowerCase().includes(q))continue
    count++
    const row=document.createElement("label"),text=document.createElement("span"),sub=document.createElement("small"),box=document.createElement("input")
    box.type="checkbox";box.checked=checked;box.disabled=busy
    text.textContent=names.join(" · ");sub.textContent=uid?"UID "+uid+(names.length>1?" · 共享":""):"未安装 · 不生效"
    text.append(sub);row.append(text,box);list.append(row)
    box.onchange=()=>{for(const p of names)box.checked?chosen.add(p):chosen.delete(p);if(only)draw();else updateCount(count)}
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
    const [p,uid]=s.split(" ");if(!validPkg(p)||!/^\d{5}$/.test(uid))continue
    if(!byUid.has(uid))byUid.set(uid,[])
    byUid.get(uid).push(p);missing.delete(p)
  }
  groups=[...byUid].map(([uid,names])=>({uid,names})).sort((a,b)=>a.names[0].localeCompare(b.names[0]))
  for(const p of missing)groups.push({uid:"",names:[p]})
  saved=value();only=false;$("selected").setAttribute("aria-pressed",false);$("query").value="";draw();$("apps").hidden=false
}
async function refresh(){
  $("apps").hidden=true;mode="";online=false
  const [status,current,pid]= (await run(ctl+"status")).split(" · ")
  if(!Object.prototype.hasOwnProperty.call(hints,current))throw Error("无法识别当前模式")
  mode=current;online=status==="Online"
  $("state").textContent=online?"运行中":"已停止";$("light").classList.toggle("on",online)
  $("detail").textContent=pid||"Android arm64";$("power").textContent=online?"停止":"启动"
  $("hint").textContent=hints[mode]+"。切换模式会启动或重启服务。"
  document.querySelectorAll("[data-mode]").forEach(b=>b.setAttribute("aria-pressed",b.dataset.mode===mode))
  if(["tun","redir","tproxy"].includes(mode)){load(await run(ctl+"list-apps"));$("save").textContent=online?"保存并重启服务":"保存 · 下次启动生效"}
}
async function act(a){
  if(busy)return
  if(!["key","panel","save"].includes(a)&&!$("apps").hidden&&value()!==saved&&!confirm("放弃未保存的应用名单更改？"))return
  busy=true;buttons();$("note").textContent="处理中…"
  try {
    if(a==="key"){
      const t=$("token");t.textContent=t.textContent?"":await run("cat /data/adb/concord-root/secret");setTimeout(()=>t.textContent="",20000);$("note").textContent="";return
    }
    if(a==="panel"){await run(ctl+a);$("note").textContent="";return}
    if(a==="save"){
      if(!["tun","redir","tproxy"].includes(mode)||!["all","deny","allow"].includes(kind)||![...chosen].every(validPkg))throw Error("应用策略无效")
      await run(ctl+"apps "+mode+" "+value())
    }else if(a!=="status"&&actions.includes(a))await run(ctl+a)
    $("note").textContent=a==="save"?"已保存应用策略":""
    await refresh()
  }catch(e){$("note").textContent=e.message;if(!mode)$("state").textContent="连接失败";else if(a!=="status")await refresh().catch(()=>{})}
  finally{busy=false;buttons()}
}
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
