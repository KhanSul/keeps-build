// node alt.js <n> <outdir> [shape] : every colour and shape as raw pictures, same maths as Art.swift
const A=require('./art.js'),fs=require('fs');const [n,out,only]=[+process.argv[2],process.argv[3],process.argv[4]];
const hx=v=>Math.floor(v+.5).toString(16).toUpperCase().padStart(2,'0');
const soften=(h,k,to)=>'#'+[1,3,5].map(i=>hx(Math.min(1,Math.max(0,parseInt(h.slice(i,i+2),16)/255*(1-k)+to*k))*255)).join('');
const TINTS={Red:'#F23B4B',Orange:'#FF8A3D',Gold:'#EDB430',Green:'#3FAE77',Teal:'#2FB3B0',Blue:'#3F7BFF',Purple:'#8B5CF6',Pink:'#F0609E',Gray:'#9A9AA3'};
const SEED={orb:12,halo:2027,aurora:41,silk:7,beams:5,petals:9,bokeh:21,horizon:3};
for(const s of A.SHAPES){if(only&&s!==only)continue;for(const [t,h] of Object.entries(TINTS)){const g=t==='Gray';
 const colors=[h,soften(A.turn(h,g?0:.045),.55,1),soften(A.turn(h,g?0:-.05),.6,0)];
 fs.writeFileSync(`${out}/${s}-${t}.rgba`,Buffer.from(A.render({seed:SEED[s],mood:'',shape:s,colors,dark:.5,glow:.65,flow:.4},n)))}}
