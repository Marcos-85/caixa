const $ = id => document.getElementById(id);
const configured = window.SUPABASE_URL && window.SUPABASE_ANON_KEY &&
  !window.SUPABASE_URL.includes("COLE_AQUI") && !window.SUPABASE_ANON_KEY.includes("COLE_AQUI");
let supabaseClient, currentUser, currentProfile, transactions=[], members=[];
const brl = n => Number(n||0).toLocaleString("pt-BR",{style:"currency",currency:"BRL"});
const today = () => new Date().toLocaleDateString("en-CA");
const isResponsible = () => currentProfile && ["admin","tesoureiro"].includes(currentProfile.role);
function safe(s){return String(s??"").replace(/[&<>"']/g,c=>({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"}[c]));}
function toast(msg){$("toast").textContent=msg;$("toast").classList.remove("hidden");setTimeout(()=>$("toast").classList.add("hidden"),3200);}
function page(name){document.querySelectorAll(".page").forEach(x=>x.classList.toggle("active",x.id===name));document.querySelectorAll(".tab").forEach(x=>x.classList.toggle("active",x.dataset.page===name));}
document.querySelectorAll(".tab").forEach(b=>b.onclick=()=>page(b.dataset.page));
document.querySelectorAll("[data-goto]").forEach(b=>b.onclick=()=>page(b.dataset.goto));

async function init(){
  if(!configured){$("authMessage").textContent="Configure a URL e a chave pública do Supabase no arquivo config.js antes de publicar.";return;}
  if(!window.supabase){$("authMessage").textContent="Não foi possível carregar o serviço de autenticação. Verifique sua conexão.";return;}
  supabaseClient=window.supabase.createClient(window.SUPABASE_URL,window.SUPABASE_ANON_KEY);
  const {data:{session}}=await supabaseClient.auth.getSession();
  if(session) await enterApp(session.user);
  supabaseClient.auth.onAuthStateChange((_event,session)=>{if(session) setTimeout(()=>enterApp(session.user),0);else showAuth();});
}
function showAuth(){$("authView").classList.remove("hidden");$("appView").classList.add("hidden");$("logoutBtn").classList.add("hidden");}
async function enterApp(user){
  currentUser=user;
  const {data:profile,error}=await supabaseClient.from("profiles").select("id,full_name,role").eq("id",user.id).single();
  if(error||!profile){$("authMessage").textContent="Seu perfil ainda não foi configurado. Peça ao administrador para verificar seu cadastro.";await supabaseClient.auth.signOut();return;}
  currentProfile=profile;
  $("authView").classList.add("hidden");$("appView").classList.remove("hidden");$("logoutBtn").classList.remove("hidden");
  $("userName").textContent=profile.full_name||user.email;
  $("roleBadge").textContent=({admin:"Administrador",tesoureiro:"Tesoureiro",membro:"Membro"})[profile.role]||"Membro";
  document.querySelectorAll(".responsible-only").forEach(el=>el.classList.toggle("hidden",!isResponsible()));
  await refresh();
}
function showAuthAfterError(msg){$("authMessage").textContent=msg;showAuth();}
$("loginForm").onsubmit=async e=>{e.preventDefault();$("authMessage").textContent="Entrando...";const {error}=await supabaseClient.auth.signInWithPassword({email:$("email").value,password:$("password").value});if(error)$("authMessage").textContent=error.message;};
$("logoutBtn").onclick=async()=>{await supabaseClient.auth.signOut();};
async function refresh(){
  const [tr,me]=await Promise.all([
    supabaseClient.from("transactions").select("id,type,description,category,amount,transaction_date,member_id,notes,created_at").order("transaction_date",{ascending:false}).order("created_at",{ascending:false}),
    supabaseClient.from("members").select("id,name,active,created_at").eq("active",true).order("name")
  ]);
  if(tr.error||me.error){toast("Erro ao carregar dados: "+(tr.error||me.error).message);return;}
  transactions=tr.data||[];members=me.data||[];render();
}
function render(){
  const income=transactions.filter(x=>x.type==="entrada").reduce((s,x)=>s+Number(x.amount),0);
  const expense=transactions.filter(x=>x.type==="saida").reduce((s,x)=>s+Number(x.amount),0);
  $("balance").textContent=brl(income-expense);$("income").textContent=brl(income);$("expense").textContent=brl(expense);$("count").textContent=transactions.length;
  const memberName=id=>members.find(m=>m.id===id)?.name||"";
  const txHTML=x=>`<article class="item"><div><strong>${safe(x.description)}</strong><small>${safe(x.category)} · ${new Date(x.transaction_date+"T12:00:00").toLocaleDateString("pt-BR")}${x.member_id?" · "+safe(memberName(x.member_id)):""}</small>${x.notes?`<small>${safe(x.notes)}</small>`:""}</div><div><div class="value ${x.type==="entrada"?"in":"out"}">${x.type==="entrada"?"+":"−"} ${brl(x.amount)}</div>${isResponsible()?`<div class="actions"><button class="secondary" onclick="editTransaction('${x.id}')">Editar</button><button class="secondary" onclick="deleteTransaction('${x.id}')">Excluir</button></div>`:""}</div></article>`;
  $("latest").innerHTML=transactions.length?transactions.slice(0,5).map(txHTML).join(""):'<div class="empty">Nenhuma movimentação registrada.</div>';
  const q=$("searchTransactions").value.toLowerCase();
  const filtered=transactions.filter(x=>(x.description+" "+x.category).toLowerCase().includes(q));
  $("transactionList").innerHTML=filtered.length?filtered.map(txHTML).join(""):'<div class="empty">Nenhuma movimentação encontrada.</div>';
  $("memberList").innerHTML=members.length?members.map(m=>`<article class="item"><div><strong>${safe(m.name)}</strong></div>${isResponsible()?`<button class="secondary" onclick="deactivateMember('${m.id}')">Desativar</button>`:""}</article>`).join(""):'<div class="empty">Nenhum membro cadastrado.</div>';
  $("transactionMember").innerHTML='<option value="">Não vinculado</option>'+members.map(m=>`<option value="${m.id}">${safe(m.name)}</option>`).join("");
}
$("searchTransactions").oninput=render;
$("newTransactionBtn").onclick=()=>openTransactionForm();
$("cancelForm").onclick=()=>$("transactionFormWrap").classList.add("hidden");
function openTransactionForm(x=null){
 if(!isResponsible())return;
 $("transactionForm").reset();$("transactionId").value=x?.id||"";
 $("formTitle").textContent=x?"Editar lançamento":"Novo lançamento";
 $("type").value=x?.type||"entrada";$("description").value=x?.description||"";
 $("category").value=x?.category||"Mensalidade";$("amount").value=x?.amount??"";
 $("transactionDate").value=x?.transaction_date||today();$("transactionMember").value=x?.member_id||"";
 $("notes").value=x?.notes||"";$("transactionFormWrap").classList.remove("hidden");
}
window.editTransaction=id=>{const x=transactions.find(t=>t.id===id);if(x){page("transactions");openTransactionForm(x);}};
window.deleteTransaction=async id=>{if(!isResponsible()||!confirm("Excluir este lançamento permanentemente?"))return;const {error}=await supabaseClient.from("transactions").delete().eq("id",id);if(error)toast(error.message);else{toast("Lançamento excluído.");await refresh();}};
$("transactionForm").onsubmit=async e=>{
 e.preventDefault();if(!isResponsible())return;
 const id=$("transactionId").value;
 const payload={type:$("type").value,description:$("description").value.trim(),category:$("category").value,amount:Number($("amount").value),transaction_date:$("transactionDate").value,member_id:$("transactionMember").value||null,notes:$("notes").value.trim()||null,created_by:currentUser.id};
 if(!(payload.amount>0)){toast("Informe um valor válido.");return;}
 const result=id?await supabaseClient.from("transactions").update(payload).eq("id",id):await supabaseClient.from("transactions").insert(payload);
 if(result.error){$("transactionMessage").textContent=result.error.message;return;}
 $("transactionFormWrap").classList.add("hidden");toast("Lançamento salvo.");await refresh();
};
$("newMemberBtn").onclick=()=>$("memberFormWrap").classList.remove("hidden");
$("cancelMember").onclick=()=>$("memberFormWrap").classList.add("hidden");
$("memberForm").onsubmit=async e=>{e.preventDefault();if(!isResponsible())return;const {error}=await supabaseClient.from("members").insert({name:$("memberName").value.trim()});if(error){$("memberMessage").textContent=error.message;return;}$("memberForm").reset();$("memberFormWrap").classList.add("hidden");toast("Membro cadastrado.");await refresh();};
window.deactivateMember=async id=>{if(!isResponsible()||!confirm("Desativar este membro? Os lançamentos antigos serão preservados."))return;const {error}=await supabaseClient.from("members").update({active:false}).eq("id",id);if(error)toast(error.message);else await refresh();};
init();

if ("serviceWorker" in navigator && location.protocol === "https:") {
  window.addEventListener("load", () => {
    navigator.serviceWorker.register("./sw.js")
      .catch(error => console.error("Falha ao registrar o aplicativo:", error));
  });
}
