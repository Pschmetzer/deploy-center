const DE=document.documentElement.lang==='de';
// theme: follows the system until you choose; the choice stays in this browser only
(function(){
  const root=document.documentElement;
  let saved=null; try{saved=localStorage.getItem('theme')}catch(e){}
  if(saved==='light'||saved==='dark') root.setAttribute('data-theme',saved);
  const current=()=>root.getAttribute('data-theme')||(matchMedia('(prefers-color-scheme: light)').matches?'light':'dark');
  function swapImages(){
    const t=current();
    document.querySelectorAll('img[data-light]').forEach(img=>{
      const pic=img.parentElement;
      if(pic&&pic.tagName==='PICTURE') pic.querySelectorAll('source').forEach(s=>s.remove());
      img.src=img.dataset[t];
    });
  }
  // the browser bar follows a manual choice: one theme-color without a media query replaces the two
  const COLORS={dark:'#0b0d12',light:'#fbfbfd'};
  function paintBar(th){const m=document.querySelectorAll('meta[name="theme-color"]');if(!m.length||!COLORS[th])return;for(let i=1;i<m.length;i++)m[i].remove();m[0].removeAttribute('media');m[0].setAttribute('content',COLORS[th])}
  // a saved choice: the bar follows it from the start (the head script only sets data-theme)
  if(root.hasAttribute('data-theme'))paintBar(root.getAttribute('data-theme'));
  // another tab changed the theme
  addEventListener('storage',e=>{if(e.key!=='theme'||(e.newValue!=='light'&&e.newValue!=='dark'&&e.newValue!==null))return;if(e.newValue===null)root.removeAttribute('data-theme');else root.setAttribute('data-theme',e.newValue);paintBar(current());swapImages();label()});
  const label=()=>document.querySelectorAll('.theme').forEach(b=>b.setAttribute('aria-label',current()==='light'?(DE?'Zum dunklen Modus wechseln':'Switch to dark mode'):(DE?'Zum hellen Modus wechseln':'Switch to light mode')));
  if(root.hasAttribute('data-theme')) swapImages();
  label();
  matchMedia('(prefers-color-scheme: light)').addEventListener('change',label);
  document.querySelectorAll('.theme').forEach(btn=>btn.addEventListener('click',()=>{
    const next=current()==='light'?'dark':'light';
    // back to what the system shows: the choice is forgotten and the page follows the system again
    const system=matchMedia('(prefers-color-scheme: light)').matches?'light':'dark';
    if(next===system)root.removeAttribute('data-theme');else root.setAttribute('data-theme',next);
    try{if(next===system)localStorage.removeItem('theme');else localStorage.setItem('theme',next)}catch(e){}
    paintBar(next); swapImages(); label();
  }));
})();
// copy buttons, with a fallback and a message for screen readers
(function(){
  const live=document.getElementById('copied');
  // the shortcut of this system: Cmd-C on a Mac or an iPhone, Ctrl-C elsewhere (the CLI tab is for Linux, WSL and CI)
  const plat=(navigator.userAgentData&&navigator.userAgentData.platform)||navigator.platform||'';
  const copyKey=/mac|iphone|ipad|ipod/i.test(plat)?'Cmd-C':'Ctrl-C';
  function fallback(text){const t=document.createElement('textarea');t.value=text;t.setAttribute('readonly','');t.style.position='fixed';t.style.opacity='0';document.body.appendChild(t);t.select();let ok=false;try{ok=document.execCommand('copy')}catch(e){}t.remove();return ok}
  document.querySelectorAll('[data-copy]').forEach(b=>b.addEventListener('click',async()=>{
    const text=b.dataset.copy; let ok=false;
    try{await navigator.clipboard.writeText(text);ok=true}catch(e){ok=fallback(text)}
    if(!ok){const pre=b.parentElement.querySelector('pre');if(pre){const r=document.createRange();r.selectNodeContents(pre);const sel=getSelection();sel.removeAllRanges();sel.addRange(r)}}
    b.textContent=ok?(DE?'Kopiert':'Copied'):(DE?'Markiert: ':'Selected: press ')+(DE?copyKey.replace('Ctrl','Strg'):copyKey);
    // Cleared first and set in the next tick: a second copy has the same text, and a live region says nothing for an unchanged one.
    if(live){live.textContent='';setTimeout(()=>{live.textContent=ok?(DE?'In die Zwischenablage kopiert':'Copied to the clipboard'):(DE?'Kopieren fehlgeschlagen; der Befehl ist markiert, drücke ':'Copying failed; the command is selected, press ')+(DE?copyKey.replace('Ctrl','Strg'):copyKey)},60)}
    clearTimeout(b._t); b._t=setTimeout(()=>{b.textContent=DE?'Kopieren':'Copy'},1600);
  }));
})();
// install tabs
(function(){
  const tabs=[...document.querySelectorAll('.tabs [role=tab]')];
  function select(t){tabs.forEach(x=>{const on=x===t;x.setAttribute('aria-selected',on);x.tabIndex=on?0:-1;document.getElementById(x.getAttribute('aria-controls')).hidden=!on})}
  tabs.forEach((t,i)=>{
    t.addEventListener('click',()=>select(t));
    t.addEventListener('keydown',e=>{const d=e.key==='ArrowRight'?1:e.key==='ArrowLeft'?-1:0;const n=d?tabs[(i+d+tabs.length)%tabs.length]:e.key==='Home'?tabs[0]:e.key==='End'?tabs[tabs.length-1]:null;if(n){select(n);n.focus();e.preventDefault()}});
  });
})();
// mobile menu: close after a link is chosen
document.querySelectorAll('.menu .panel a').forEach(a=>a.addEventListener('click',()=>a.closest('details').removeAttribute('open')));
// and Escape or a click outside it
document.addEventListener('keydown',e=>{if(e.key!=='Escape')return;document.querySelectorAll('details.menu[open]').forEach(d=>{d.removeAttribute('open');d.querySelector('summary').focus()})});
document.addEventListener('click',e=>{document.querySelectorAll('details.menu[open]').forEach(d=>{if(!d.contains(e.target))d.removeAttribute('open')})});
// sticky download on phones, once the hero button is out of view and before the final call to action
(function(){
  const s=document.getElementById('sticky'), dl=document.getElementById('dl'), fin=document.querySelector('.final'), foot=document.querySelector('footer');
  if(!s||!dl||!fin||!('IntersectionObserver' in window)) return;
  // Hidden (not only moved away) while it is not shown: out of the tab order and invisible to screen readers.
  s.inert=true;
  let heroOut=false, finalIn=false, footIn=false;
  const upd=()=>{const on=heroOut&&!finalIn&&!footIn;s.classList.toggle('show',on);s.inert=!on};
  new IntersectionObserver(es=>{heroOut=!es[0].isIntersecting&&es[0].boundingClientRect.top<0;upd()}).observe(dl);
  new IntersectionObserver(es=>{finalIn=es[0].isIntersecting;upd()}).observe(fin);
  // in the footer the bar would cover its links
  if(foot) new IntersectionObserver(es=>{footIn=es[0].isIntersecting;upd()}).observe(foot);
})();
// push simulation: 14 pushes, 3 connected projects, about 6 cents a build
(function(){
  const A=document.getElementById('laneA'),B=document.getElementById('laneB');
  const bA=document.getElementById('billA'),bB=document.getElementById('billB');
  const cA=document.getElementById('costA'),cB=document.getElementById('costB');
  const ctl=document.getElementById('animctl');
  const mq=matchMedia('(prefers-reduced-motion: reduce)');const reduce=mq.matches;
  const msgs=['fix typo','bump deps','wip','tweak css','add test','readme','refactor','fix lint','agent: step 3','agent: fix test','agent: rename','copy edits','try again','final'];
  const PER=0.06, PROJECTS=3, PUSHES=14;
  let n=0,a=0,paused=false,timer=null,started=false;
  const money=v=>DE?'≈ '+v.toFixed(2).replace('.',',')+' $ heute':'≈ $'+v.toFixed(2)+' today';
  function chip(el,cls,txt){const s=document.createElement('span');s.className='tick '+cls;s.textContent=txt;el.appendChild(s)}
  function reset(){A.innerHTML='';B.innerHTML='';n=0;a=0;bA.textContent=0;bB.textContent=0;cA.textContent=money(0);cB.textContent=money(0)}
  function finish(){B.querySelectorAll('.wait').forEach(e=>e.remove());chip(B,'ok',DE?'✓ ein Deploy · '+PUSHES+' Commits · '+PROJECTS+' Builds':'✓ one deploy · '+PUSHES+' commits · '+PROJECTS+' builds');bB.textContent=PROJECTS;cB.textContent=money(PROJECTS*PER)}
  function step(){
    if(paused) return;
    if(n>=PUSHES){finish();timer=setTimeout(()=>{if(paused)return;reset();step()},3200);return}
    const m=msgs[n%msgs.length]; n++;
    a+=PROJECTS; chip(A,'',`${DE?'Build':'build'} ×${PROJECTS} · ${m}`); bA.textContent=a; cA.textContent=money(a*PER);
    chip(B,'wait',`${DE?'wartet':'waiting'} · ${m}`);
    timer=setTimeout(step,520);
  }
  function still(){reset();for(let i=0;i<PUSHES;i++)chip(A,'',`${DE?'Build':'build'} ×${PROJECTS}`);a=PUSHES*PROJECTS;bA.textContent=a;cA.textContent=money(a*PER);finish()}
  ctl.addEventListener('click',()=>{
    paused=!paused; ctl.setAttribute('aria-pressed',paused); ctl.textContent=paused?(DE?'Animation abspielen':'Play animation'):(DE?'Animation pausieren':'Pause animation');
    if(!paused&&started){clearTimeout(timer);if(n>=PUSHES)reset();step()}
  });
  // the system setting may change while the page is open
  mq.addEventListener&&mq.addEventListener('change',e=>{
    clearTimeout(timer);timer=null;
    if(e.matches){still();ctl.hidden=true}
    // motion allowed again: start now (with reduced motion at load, the start on scroll was never set up)
    else{ctl.hidden=false;paused=false;ctl.setAttribute('aria-pressed',false);ctl.textContent=DE?'Animation pausieren':'Pause animation';reset();started=true;step()}
  });
  // a hidden tab pauses the loop; it goes on when the tab is visible again (unless paused by hand or reduced motion is on)
  document.addEventListener('visibilitychange',()=>{
    if(document.hidden){clearTimeout(timer);timer=null}
    else if(started&&!paused&&!timer&&!mq.matches){if(n>=PUSHES)reset();step()}
  });
  if(reduce){still();ctl.hidden=true;return}
  const io=new IntersectionObserver(es=>{if(es[0].isIntersecting){io.disconnect();started=true;step()}},{threshold:.3});
  io.observe(A);
})();

// "This page is also in German/English": a quiet line when the browser asks for the other language. No redirect, no
// cookie; closing it is remembered for this tab only.
(function () {
  var here = document.documentElement.lang === 'de' ? 'de' : 'en', other = here === 'de' ? 'en' : 'de';
  var alt = document.querySelector('link[rel="alternate"][hreflang="' + other + '"]');
  if (!alt || !navigator.languages && !navigator.language) return;
  var asked = (navigator.languages && navigator.languages.length ? navigator.languages : [navigator.language]).map(function (l) { return String(l).toLowerCase().slice(0, 2); });
  var first = asked.indexOf(other), mine = asked.indexOf(here);
  if (first < 0 || (mine >= 0 && mine < first)) return;
  try { if (sessionStorage.getItem('langhint')) return; } catch (e) {}
  var bar = document.createElement('p');
  bar.className = 'langhint';
  bar.lang = other;
  var a = document.createElement('a');
  a.href = alt.getAttribute('href');
  a.hreflang = other;
  a.textContent = other === 'de' ? 'Auf Deutsch lesen' : 'Read in English';
  var x = document.createElement('button');
  x.type = 'button';
  x.textContent = '×';
  x.setAttribute('aria-label', other === 'de' ? 'Hinweis schließen' : 'Close this note');
  x.addEventListener('click', function () { try { sessionStorage.setItem('langhint', '1'); } catch (e) {} bar.remove(); });
  bar.appendChild(document.createTextNode(other === 'de' ? 'Diese Seite gibt es auch auf Deutsch. ' : 'This page is also available in English. '));
  bar.appendChild(a);
  bar.appendChild(x);
  document.body.insertBefore(bar, document.body.firstChild);
})();
