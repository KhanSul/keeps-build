// Playlist cover: a pure function of its settings. Mirrored in keeps/ios/Keeps/Art.swift; keep both alike.
const Art=(()=>{
const SHAPES=['orb','halo','aurora','silk','beams','petals','bokeh','horizon'];
const MOODS={
 calm:   {shape:['silk','orb','horizon'],   colors:[['#7FB7C9','#C9DDD8','#4A6FA5'],['#9DB8A6','#E3E2C8','#5B8A8F'],['#A8C5DA','#F1E9DC','#6F8FAF']],dark:.25,glow:.45,flow:.35},
 evening:{shape:['horizon','aurora','orb'], colors:[['#FF7A45','#FFC38B','#6B2F6E'],['#E8543F','#F7B267','#2B3A78'],['#F2836B','#FFD6A0','#40336B']],dark:.4,glow:.55,flow:.4},
 night:  {shape:['halo','bokeh','orb'],     colors:[['#4C6FFF','#A9C1FF','#1B1F5E'],['#6A5CFF','#C2B5FF','#0F4C75'],['#2FA4C7','#BFE9F2','#1A2350']],dark:.65,glow:.6,flow:.3},
 energy: {shape:['beams','petals','silk'],  colors:[['#FF2E4C','#FFB800','#FF6B00'],['#F4275E','#FFE14D','#7A1FFF'],['#00C2A8','#F5FF7A','#0066FF']],dark:.15,glow:.85,flow:.75},
 dream:  {shape:['aurora','petals','bokeh'],colors:[['#F2A7C3','#B9A7F2','#7CC6E8'],['#E7A6E0','#FFD9C2','#6D8DF0'],['#A5E3D3','#D9C8FF','#F0A3B8']],dark:.2,glow:.6,flow:.7},
 rain:   {shape:['aurora','bokeh','silk'],  colors:[['#6D8A9C','#C4D3DA','#2F4B5C'],['#4F7F86','#B4CFC9','#26354A'],['#7C86A8','#CDD2E4','#333B5A']],dark:.5,glow:.4,flow:.5}};
// Turns a colour around the wheel by d (0...1), so the same palette never repeats exactly.
const turn=(h,d)=>{let[r,g,b]=[1,3,5].map(i=>parseInt(h.slice(i,i+2),16)/255),M=Math.max(r,g,b),m=Math.min(r,g,b),c=M-m,H=0;
 if(c)H=M===r?((g-b)/c+6)%6:M===g?(b-r)/c+2:(r-g)/c+4;H=(H/6+d+1)%1;const s=M?c/M:0;
 return'#'+[5,3,1].map(n=>{const k=(n+H*6)%6;return Math.floor((M-M*s*Math.max(0,Math.min(k,4-k,1)))*255+.5).toString(16).padStart(2,'0').toUpperCase()}).join('')};
function rng(seed){let a=seed>>>0;return()=>{a=(a+0x6D2B79F5)>>>0;let t=Math.imul(a^(a>>>15),a|1)>>>0;t=(t^(t+Math.imul(t^(t>>>7),t|61)))>>>0;return((t^(t>>>14))>>>0)/4294967296}}
const lin=h=>[1,3,5].map(i=>Math.pow(parseInt(h.slice(i,i+2),16)/255,2.2));
const G=(v,w)=>Math.exp(-(v*v)/(w*w)), T=Math.PI*2, S=Math.sin, ss=(a,b,v)=>{v=Math.min(1,Math.max(0,(v-a)/(b-a)));return v*v*(3-2*v)};
function make(seed,mood){const r=rng(seed),k=Object.keys(MOODS),name=mood||k[Math.floor(r()*k.length)],m=MOODS[name];
 const shape=m.shape[Math.floor(r()*m.shape.length)],pal=m.colors[Math.floor(r()*m.colors.length)],d=(r()-.5)*.14;
 return{seed,mood:name,shape,colors:pal.map(c=>turn(c,d)),dark:m.dark,glow:m.glow,flow:m.flow,icon:null}}
function render(p,n){
 const r=rng(p.seed^0x9E3779B9),R=Array.from({length:40},r),c=p.colors.map(lin),K=c.length,out=new Uint8ClampedArray(n*n*4),noise=rng(p.seed+7);
 const expo=(.55+1.9*p.glow)*(1-.72*p.dark),f=p.flow*({orb:.22,horizon:.8,petals:.55,halo:.7}[p.shape]||1),ca=Math.cos((R[0]-.5)*1.1),sa=S((R[0]-.5)*1.1);
 for(let j=0;j<n;j++)for(let i=0;i<n;i++){
  const u=(i+.5)/n*2-1,v=(j+.5)/n*2-1;
  let x=u*ca-v*sa,y=u*sa+v*ca;
  const x0=x,y0=y;
  x+=f*(.30*S(1.9*y0+R[1]*T+.9*S(1.4*x0+R[2]*T))+.12*S(3.7*y0+2.3*x0+R[3]*T));
  y+=f*(.26*S(1.7*x0+R[4]*T+.8*S(1.6*y0+R[5]*T))+.10*S(3.3*x0-2.6*y0+R[6]*T));
  let L=[0,0,0]; const add=(t,I)=>{t=((t%1)+1)%1*K;const a=Math.floor(t)%K,b=(a+1)%K,w=t-Math.floor(t);for(let q=0;q<3;q++)L[q]+=I*(c[a][q]*(1-w)+c[b][q]*w)};
  if(p.shape==='orb'){
   const cx=(R[7]-.5)*.35,cy=(R[8]-.5)*.35,rad=.52+.16*R[9],dx=x-cx,dy=y-cy,d=Math.hypot(dx,dy),an=R[10]*T,q=(dx*Math.cos(an)+dy*S(an))/rad,z=Math.sqrt(Math.max(0,1-d*d/(rad*rad)));
   const side=ss(-.7,1,q);
   const o=Math.max(0,d-rad),inn=1-ss(rad-.012,rad+.012,d);
   add(.05+.3*q,inn*(.06+.45*Math.pow(1-z,2.2)*(.12+side)+.30*side*side*side));add(.6+.2*q,inn*1.25*Math.pow(1-z,5)*side);
   add(.33+.25*q,(1-inn)*(.95*Math.exp(-o*9)+.34*Math.exp(-o*2.1))*(.06+.94*side*side));add(.66,.07*Math.exp(-d*.9));
  }else if(p.shape==='halo'){
   const cx=(R[7]-.5)*.3,cy=(R[8]-.5)*.3;
   for(let k=0;k<3;k++){const dx=x-cx-(R[9+k]-.5)*.22,dy=y-cy-(R[12+k]-.5)*.22,d=Math.hypot(dx,dy),a=Math.atan2(dy,dx),rr=.34+.17*k+.06*R[15+k],m=.35+.65*Math.pow(.5+.5*Math.cos(a-R[18+k]*T),1.5),e=d-rr;
    add(k*.33+.12*Math.cos(a),m*(1.1*G(e,.022+.02*k)+.55*Math.exp(-Math.abs(e)*(e<0?4.5:9))))}
   add(.8,.07);
  }else if(p.shape==='aurora'){
   for(let k=0;k<4;k++){const b=.62-.36*k+.2*(R[7+k]-.5)+.22*S(x*(1.3+R[11+k]*1.4)+R[15+k]*T)+.09*S(x*(3+2*R[19+k])+R[23+k]*T),t=b-y,st=.55+.45*S(x*(9+8*R[27+k])+R[31+k]*T+2*S(x*3.1+k)+t*1.2);
    const I=t>0?Math.exp(-t*(2.1+1.3*R[11+k]))*(.45+.55*st*Math.exp(-t*.8)):Math.exp(t*15);add(.1+k*.27+t*.35,I*.62)}
  }else if(p.shape==='silk'){
   const w=1.5+1.1*R[7],g=x*.8+y*.6+.38*S(1.7*y-1.1*x+R[8]*T)+.16*S(3.9*x+1.3*y+R[9]*T),ph=g*w*T*.62+R[10]*T,h=S(ph)+.38*S(ph*2.07+2.2*S(1.3*x-.8*y+R[11]*T)),sl=Math.cos(ph)+.79*Math.cos(ph*2.07+2.2*S(1.3*x-.8*y+R[11]*T));
   const lit=ss(-1.5,1.75,sl),q=.5+.36*h;
   add(.08+.30*q,.05+.42*lit*lit);add(.40+.22*q,.62*Math.pow(lit,4)*(.35+.65*q));add(.72,1.0*Math.pow(lit,16)*(.3+.7*q));
  }else if(p.shape==='beams'){
   const an=R[7]*T,sx=Math.cos(an)*1.25,sy=S(an)*1.25,dx=x-sx,dy=y-sy,d=Math.hypot(dx,dy),a=Math.atan2(-(dx*-S(an)+dy*Math.cos(an)),-(dx*Math.cos(an)+dy*S(an)));
   for(let k=0;k<7;k++){const q=(R[8+k]-.5)*1.7,w=.025+.10*R[15+k]*R[15+k]+.02;add(k*.21+.1*d,(.35+.65*R[22+k])*(G(a-q,w)+.25*G(a-q,w*3.5))*Math.exp(-d*.42)*1.15)}
   add(.33,.95*Math.exp(-d*2.6));add(.0,.10);
  }else if(p.shape==='petals'){
   const N=5+Math.floor(R[7]*4),cx=(R[8]-.5)*.3,cy=(R[9]-.5)*.3;
   for(let k=0;k<N;k++){const a=(k+R[10])/N*T,dx=x-cx,dy=y-cy,px=dx*Math.cos(a)+dy*S(a),py=-dx*S(a)+dy*Math.cos(a),e=Math.hypot((px-.44)/.50,py/(.21+.09*R[11]))-1;
    const k1=1-ss(-.03,.03,e);add(k/N*.8+.35*px,k1*(.10+.48*Math.exp(Math.min(0,e)*6)*(.3+.7*ss(-.1,.9,px))));add(k/N*.8,(1-k1)*.36*Math.exp(-Math.max(0,e)*8))}
   add(.5,.85*Math.exp(-Math.hypot(x-cx,y-cy)*6));add(.75,.05);
  }else if(p.shape==='bokeh'){
   for(let k=0;k<11;k++){const px=(((R[7+k]*7.13)%1)-.5)*2.1,py=(((R[18+k]*5.71)%1)-.5)*2.1,rr=.10+.34*R[7+k]*R[29+k%10],d=Math.hypot(x0+f*.25*(x-x0)-px,y0+f*.25*(y-y0)-py),e=.015+.10*R[28-k%9],b=.25+.6*R[18+k];
    add(k*.19,b*((1-ss(rr-e,rr+e,d))*(.40+.45*ss(0,rr,d))+.28*Math.exp(-Math.max(0,d-rr)*5)))}
   add(.8+.15*y,.08);
  }else{
   const hy=.18+.22*(R[7]-.5),cx=(R[8]-.5)*.5,yy=v+.10*u*(R[0]-.5),t=yy-hy,rad=.34+.16*R[9],d=Math.hypot(u-cx,(yy-hy)+.26*(R[10]-.35));
   if(t<0){add(.34+.18*t,.95*(1-ss(rad-.03,rad+.02,d))*(.55+.45*ss(-rad,.1,t+rad*.4)));add(.02-.3*t,.55*Math.exp(-Math.max(0,d-rad)*2.3));add(.66,.28*Math.exp(t*1.1))}
   else{const w=rad*(.75+1.1*t),rip=.5+.5*S(t*(46-20*t)+3*S(x*2.2+t*7+R[11]*T));add(.2+.3*t,G(u-cx+.12*(x-x0),w)*(.30+.8*rip*rip)*Math.exp(-t*1.5));add(.66,.10*Math.exp(-t*1.1))}
   add(.3,.55*G(t,.010)*G(u-cx,.8));
  }
  const vg=1-.28*(u*u+v*v)*.5,gr=(noise()-.5)*.022,o=(j*n+i)*4,mx=Math.max(L[0],L[1],L[2]),wh=Math.max(0,mx-.75)*.35;
  for(let q=0;q<3;q++){const base=c[K-1][q]*.10*(1-p.dark)+.004,e=1-Math.exp(-(L[q]+wh+base)*expo*vg*1.9);out[o+q]=(Math.pow(e,1/2.2)+gr)*255}
  out[o+3]=255}
 return out}
return{SHAPES,MOODS,make,render,rng,turn}})();
if(typeof module!=='undefined')module.exports=Art;
