const ctl = "sh /data/adb/modules/concord_root/ctl.sh "
const actions = ["start","stop","restart","status","panel","mode tun","mode tproxy","mode redir","mode mixed"]
function run(cmd) {
  return new Promise((resolve,reject)=>{
    const id="concord_"+Date.now()
    const timer=setTimeout(()=>{delete window[id];reject(Error("操作超时，请刷新状态"))},65000)
    window[id]=(code,out,err)=>{clearTimeout(timer);delete window[id];if(+code)reject(Error(err||out||"操作失败"));else resolve(out.trim())}
    ksu.exec(cmd,"{}",id)
  })
}
async function act(a){
  const buttons=document.querySelectorAll("button")
  buttons.forEach(b=>b.disabled=true)
  const note=document.querySelector("#note")
  note.textContent=""
  try {
    if(a==="key"){
      const box=document.querySelector("#token")
      box.textContent=box.textContent?"":await run("cat /data/adb/concord-root/secret")
      setTimeout(()=>box.textContent="",20000)
    } else if(actions.includes(a)&&a!=="status") note.textContent=await run(ctl+a)
    document.querySelector("#state").textContent=await run(ctl+"status")
  } catch(e){note.textContent=e.message} finally{buttons.forEach(b=>b.disabled=false)}
}
if(window.ksu && typeof ksu.exec==="function"){
  document.querySelectorAll("button").forEach(b=>b.onclick=()=>act(b.dataset.act||b.id))
  act("status")
} else document.querySelector("#state").textContent="当前管理器不支持 KSU WebUI，请用模块 Action 或本机浏览器。"
