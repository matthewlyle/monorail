use std::{env,fs,thread,fmt::Write,time::Instant};
type V=[f32;3];const N:usize=64;
fn lin(c:f32)->f32{if c<=0.04045{c/12.92}else{((c+0.055)/1.055).powf(2.4)}}
fn enc(c:f32)->u8{let c=c.clamp(0.,1.);(255.*if c<=0.0031308{12.92*c}else{1.055*c.powf(1./2.4)-0.055}).round()as u8}
fn lab([r,g,b]:V)->V{let l=(0.41222147*r+0.53633254*g+0.05144599*b).cbrt();let m=(0.2119035*r+0.6806995*g+0.10739696*b).cbrt();let s=(0.08830246*r+0.28171884*g+0.6299787*b).cbrt();
 [0.21045426*l+0.7936178*m-0.00407205*s,1.9779985*l-2.4285922*m+0.4505937*s,0.02590404*l+0.78277177*m-0.80867577*s]}
fn rgb([l,a,b]:V)->V{let x=(l+0.39633778*a+0.21580376*b).powi(3);let y=(l-0.10556135*a-0.06385417*b).powi(3);let z=(l-0.08948418*a-1.2914855*b).powi(3);
 [4.0767417*x-3.3077116*y+0.23096993*z,-1.268438*x+2.6097574*y-0.3413194*z,-0.00419609*x-0.7034186*y+1.7076147*z]}
fn chroma(c:&V)->f32{c[1].hypot(c[2])}
fn fit(mut c:V)->V{for _ in 0..40{if rgb(c).iter().all(|v|(-0.0005..=1.0005).contains(v)){break}c[1]*=0.95;c[2]*=0.95}c}
fn hex(c:V)->String{let r=rgb(fit(c)).map(enc);format!("#{:02x}{:02x}{:02x}",r[0],r[1],r[2])}
fn lum(c:V)->f32{let r=rgb(fit(c));0.2126*r[0].clamp(0.,1.)+0.7152*r[1].clamp(0.,1.)+0.0722*r[2].clamp(0.,1.)}
fn con(a:f32,b:f32)->f32{let(h,l)=(a.max(b),a.min(b));(h+0.05)/(l+0.05)}
fn d2(a:&V,b:&V)->f32{(0..3).map(|i|(a[i]-b[i]).powi(2)).sum()}
fn mix(a:V,b:V,t:f32)->V{[a[0]+(b[0]-a[0])*t,a[1]+(b[1]-a[1])*t,a[2]+(b[2]-a[2])*t]}

fn hue(c:&V)->f32{c[2].atan2(c[1]).to_degrees().rem_euclid(360.)}
fn y(c:V)->f32{let r=rgb(fit(c)).map(|v|enc(v)as f32/255.);let v=0.2126729*r[0].powf(2.4)+0.7151522*r[1].powf(2.4)+0.072175*r[2].powf(2.4);if v<0.022{v+(0.022-v).powf(1.414)}else{v}}
fn apca(t:V,b:V)->f32{let(t,b)=(y(t),y(b));let s=if b>t{(b.powf(0.56)-t.powf(0.57))*1.14}else{(b.powf(0.65)-t.powf(0.62))*1.14};if s.abs()<0.1{0.}else{(s.abs()-0.027)*100.}}
#[derive(Clone,Copy,PartialEq)]enum T{Dark,Light,Vivid}
fn dark_ink(t:T)->bool{t!=T::Dark}
fn band(t:T)->(f32,f32,f32){match t{T::Dark=>(0.24,0.47,0.16),T::Light=>(0.86,0.955,0.055),T::Vivid=>(0.7,0.84,0.2)}}
struct Out{t:T,key:V,kink:V,ink:V,dim:V,w:[V;36],cr:f32,cd:f32,ai:f32,ad:f32}
fn finish(g:[V;36],mut key:V,t:T,mono:bool)->Out{
 let(ai,ad)=if t==T::Vivid{(60.,45.)}else{(75.,55.)};
 let(mut lo,mut hi,cap)=band(t);let(mn,mx)=g.iter().fold((9f32,-9f32),|(a,b),c|(a.min(c[0]),b.max(c[0])));
 let span=(mx-mn).max(0.001);let need=((mx-mn)*1.2).clamp(0.02,hi-lo);
 let mid0=(mn+mx)/2.;let c0=mid0.clamp(lo+need/2.,hi-need/2.);lo=c0-need/2.;hi=c0+need/2.;
 let kc=chroma(&key);let u=if mono||kc<0.02{[0.;3]}else{[0.,key[1]/kc,key[2]/kc]};
 let ink=if dark_ink(t){[0.2,u[1]*0.03,u[2]*0.03]}else{[0.98,u[1]*0.012,u[2]*0.012]};
 let make=|lo:f32,hi:f32|g.map(|c|{let q=if mx-mn<0.02{0.5}else{(c[0]-mn)/span};let ch=chroma(&c);let k=if mono||ch<0.008{0.}else if ch>cap{cap/ch}else{1.};fit([lo+(hi-lo)*q,c[1]*k,c[2]*k])});
 let mut w=make(lo,hi);for _ in 0..60{let cr=w.iter().map(|c|con(lum(ink),lum(*c))).fold(99.,f32::min);let ap=w.iter().map(|c|apca(ink,*c)).fold(999.,f32::min);if cr>=7.&&ap>=ai{break}if dark_ink(t){lo+=0.008;hi=(hi+0.008).min(0.97)}else{hi-=0.008;lo=(lo-0.008).max(0.12)}w=make(lo,hi)}
 let worst=*w.iter().min_by(|a,b|con(lum(ink),lum(**a)).total_cmp(&con(lum(ink),lum(**b)))).unwrap();
 let mut m=0.34;let mut dim;loop{dim=mix(ink,worst,m);if m<=0.||w.iter().all(|c|con(lum(dim),lum(*c))>=4.5&&apca(dim,*c)>=ad){break}m-=0.02}
 if mono{key=[key[0].clamp(0.3,0.9),0.,0.]}else if(80.0..125.0).contains(&hue(&key))&&key[0]<0.7&&kc>0.05{key[0]=0.76}else{key[0]=key[0].clamp(0.42,0.88)}key=fit(key);
 let d=[0.2,u[1]*0.03,u[2]*0.03];let l=[0.985,0.,0.];let kink=if con(lum(d),lum(key))>con(lum(l),lum(key)){d}else{l};
 let f=|h:&dyn Fn(&V)->f32|w.iter().map(h).fold(999.,f32::min);
 Out{t,key,kink,ink,dim,w,cr:f(&|c|con(lum(ink),lum(*c))),cd:f(&|c|con(lum(dim),lum(*c))),ai:f(&|c|apca(ink,*c)),ad:f(&|c|apca(dim,*c))}}
fn km(p:&[[f32;5]],k:usize)->(Vec<[f32;5]>,Vec<usize>){let d=|a:&[f32;5],b:&[f32;5]|(0..5).map(|i|(a[i]-b[i]).powi(2)).sum::<f32>();
 let mut c=vec![p[p.len()/2+N/2]];let mut near:Vec<f32>=p.iter().map(|q|d(q,&c[0])).collect();
 while c.len()<k{let i=(0..p.len()).max_by(|&a,&b|near[a].total_cmp(&near[b])).unwrap();c.push(p[i]);for(j,q)in p.iter().enumerate(){near[j]=near[j].min(d(q,&p[i]))}}
 let mut a=vec![0;p.len()];for _ in 0..10{let mut s=vec![[0f32;6];k];for(j,q)in p.iter().enumerate(){let b=(0..k).min_by(|&x,&z|d(q,&c[x]).total_cmp(&d(q,&c[z]))).unwrap();a[j]=b;for i in 0..5{s[b][i]+=q[i]}s[b][5]+=1.}for i in 0..k{if s[i][5]>0.{for z in 0..5{c[i][z]=s[i][z]/s[i][5]}}}}(c,a)}
fn peak(px:&mut Vec<V>)->V{px.sort_by(|a,b|chroma(b).total_cmp(&chroma(a)));let n=(px.len()/4).max(1);let mut s=[0f32;3];for c in &px[..n]{for i in 0..3{s[i]+=c[i]/n as f32}}s}
fn blur(p:&[f32],r:i32)->Vec<f32>{let n=N as i32;let pass=|p:&[f32],h:bool|{(0..n*n).map(|i|{let(x,yy)=(i%n,i/n);let mut s=0.;for d in -r..=r{let(a,b)=if h{((x+d).clamp(0,n-1),yy)}else{(x,(yy+d).clamp(0,n-1))};s+=p[(b*n+a)as usize]}s/(2*r+1)as f32}).collect::<Vec<_>>()};pass(&pass(p,true),false)}
fn tone(l:f32,c:f32)->T{if l>0.6&&c>0.085{T::Vivid}else if l>0.71{T::Light}else{T::Dark}}
fn load(d:&[u8],w:usize,h:usize)->Vec<V>{let t:Vec<f32>=(0..256).map(|i|lin(i as f32/255.)).collect();
 let at=|x:usize,yy:usize|{let q=(yy*w+x)*3;lab([t[d[q]as usize],t[d[q+1]as usize],t[d[q+2]as usize]])};
 // thin plain border: skip it, unless it is deep enough to be the design
 let maxb=w.min(h)*14/100;let ring=|b:usize|{let mut v=vec![];for i in(b..w-b).step_by(5){v.push(at(i,b));v.push(at(i,h-1-b))}for i in(b..h-b).step_by(5){v.push(at(b,i));v.push(at(w-1-b,i))}let m=v.iter().map(|c|c[0]).sum::<f32>()/v.len()as f32;let plain=v.iter().filter(|c|(c[0]-m).abs()<0.05&&chroma(c)<0.025).count()as f32/v.len()as f32;plain>0.93&&(m>0.9||m<0.2)};
 let mut b=0;while b<=maxb&&ring(b){b+=1}if b>maxb{b=0}else if b>0{b+=2}
 let(x0,y0,cw,ch)=(b,b,w-2*b,h-2*b);let mut p=Vec::with_capacity(N*N);
 for yy in 0..N{for x in 0..N{let(ya,yb)=(y0+yy*ch/N,y0+((yy+1)*ch/N).max(yy*ch/N+1));let(xa,xb)=(x0+x*cw/N,x0+((x+1)*cw/N).max(x*cw/N+1));let mut a=[0f32;3];for j in ya..yb{for q in d[(j*w+xa)*3..(j*w+xb)*3].chunks_exact(3){for c in 0..3{a[c]+=t[q[c]as usize]}}}let n=((yb-ya)*(xb-xa))as f32;p.push(lab(a.map(|v|v/n)))}}p}
fn run(p:&[V])->(usize,[Out;3]){let nn=(N*N)as f32;let mut cs:Vec<f32>=p.iter().map(chroma).collect();cs.sort_by(f32::total_cmp);let mono=cs[cs.len()*95/100]<0.03;
 let pos=|i:usize|((i%N)as f32/(N-1)as f32,(i/N)as f32/(N-1)as f32);
 // 1. hue vote (after Material's Score): one source colour, a room in that hue and its runner-up
 let flat:Vec<[f32;5]>=p.iter().map(|c|[c[0],c[1],c[2],0.,0.]).collect();let(c,a)=km(&flat,16);let mut n=vec![0f32;16];for i in &a{n[*i]+=1./nn}
 let avg={let mut s=[0f32;3];for q in p{for i in 0..3{s[i]+=q[i]/nn}}s};let hd=|a:&V,b:&V|{let d=(hue(a)-hue(b)).abs();d.min(360.-d)};
 // 3. setting and subject (after sheraff/palette): room from outside the centre, key from what stands out
 let edge:Vec<bool>=(0..N*N).map(|i|{let(x,yy)=pos(i);x.min(1.-x).min(yy).min(1.-yy)<0.16}).collect();let ch:Vec<Vec<f32>>=(0..3).map(|z|p.iter().map(|c|c[z]*if z==0{1.}else{2.}).collect()).collect();
 let mut sal=vec![0f32;N*N];for(a,b)in[(1,6),(2,14)]{for z in &ch{let(f,s)=(blur(z,a),blur(z,b));for i in 0..N*N{sal[i]+=(f[i]-s[i]).powi(2)}}}for v in &mut sal{*v=v.sqrt()}let sm=sal.iter().sum::<f32>()/nn;
 let ep:Vec<[f32;5]>=(0..N*N).filter(|&i|edge[i]).map(|i|flat[i]).collect();let(ec,ea)=km2(&ep,6);let mut en=vec![0f32;6];for i in &ea{en[*i]+=1./ep.len()as f32}let mut or:Vec<usize>=(0..6).collect();or.sort_by(|a,b|en[*b].total_cmp(&en[*a]));
 let v3=|i:usize|[ec[i][0],ec[i][1],ec[i][2]];let s1=v3(or[0]);let s2=or[1..].iter().filter(|&&i|en[i]>0.1).map(|&i|v3(i)).max_by(|a,b|d2(a,&s1).total_cmp(&d2(b,&s1))).unwrap_or(s1);
 let mut cw=vec![0f32;16];for i in 0..N*N{cw[a[i]]+=(sal[i]/sm).min(4.)/nn}
 let key=(0..16).filter(|&i|n[i]>0.006).map(|i|[c[i][0],c[i][1],c[i][2]]).zip((0..16).filter(|&i|n[i]>0.006)).max_by(|(q,i),(r,j)|{let f=|q:&V,i:usize|(chroma(q)+0.01)*cw[i].powf(0.35)*(0.25+d2(q,&s1).sqrt());f(q,*i).total_cmp(&f(r,*j))}).map(|x|x.0).unwrap_or(avg);
 let plain=en[or[0]]>0.8||d2(&s1,&s2)<0.004;
 let punch=20.;let glow=0.55;
 let eg:[V;36]=std::array::from_fn(|q|{let(x,yy)=((q%6)as f32/5.,(q/6)as f32/5.);let mut s=[0f32;3];let mut w=0.;let mut cc=0.;for i in 0..N*N{if edge[i]{let(a,b)=pos(i);let k=(-((a-x).powi(2)+(b-yy).powi(2))*9.).exp()*(1.+punch*chroma(&p[i]));for z in 0..3{s[z]+=p[i][z]*k}cc+=chroma(&p[i])*k;w+=k}}let mut v=s.map(|v|v/w);let(c,t)=(chroma(&v),cc/w);if c>0.012{let f=(t*0.9/c).clamp(1.,1.7);v[1]*=f;v[2]*=f}v});
 let far=if chroma(&s1)<0.03||chroma(&key)<0.03{0.}else{((hd(&s1,&key)-60.)/90.).clamp(0.,1.)};let gw=if plain{0.12}else{glow}*(1.-0.75*far);
 let g:[V;36]=std::array::from_fn(|q|{let(x,yy)=((q%6)as f32/5.,(q/6)as f32/5.);let b=if plain{s1}else{let m=mix(eg[q],s1,0.25);let want=chroma(&s1).max(chroma(&m));let c=chroma(&m);if c>0.01{let f=(want/c).min(1.6);[m[0],m[1]*f,m[2]*f]}else{m}};let gl=(-((x-1.).powi(2)+(yy-1.).powi(2))*2.2).exp()*gw;let mut m=mix(b,key,gl);let c=chroma(&m);let want=chroma(&b)*(1.-gl)+chroma(&key)*gl;if c>0.012{let f=(want/c).min(1.5);m[1]*=f;m[2]*=f}m});
 let em=[0.,eg.iter().map(chroma).sum::<f32>()/36.];
 // lightness from the plain average: strong colours are weighted up above, and they are often darker
 let el=ep.iter().map(|c|c[0]).sum::<f32>()/ep.len()as f32;
 let mut t=tone(s1[0]*0.6+el*0.4,if plain{chroma(&s1)}else{chroma(&s1).min(em[1]*1.2)});
 // a red light enough for dark text is pink, so strong reds go deep with light text
 if t==T::Vivid&&chroma(&s1)>0.19&&s1[0]<0.7&&(hue(&s1)<43.||hue(&s1)>345.){t=T::Dark}
 // a pale edge alone does not make a dark picture light
 if t==T::Light&&avg[0]<0.6&&s1[0]*0.6+el*0.4<0.8{t=T::Dark}
 (match t{T::Dark=>0,T::Light=>1,T::Vivid=>2},[T::Dark,T::Light,T::Vivid].map(|t|finish(g,key,t,mono)))}
fn km2(p:&[[f32;5]],k:usize)->(Vec<[f32;5]>,Vec<usize>){let mut q=p.to_vec();while q.len()<N/2+1{q.extend_from_slice(p)}km_at(&q,k)}
fn km_at(p:&[[f32;5]],k:usize)->(Vec<[f32;5]>,Vec<usize>){km(p,k)}
fn main(){let dir=env::args().nth(1).unwrap();let mut f:Vec<_>=fs::read_dir(&dir).unwrap().map(|e|e.unwrap().path()).collect();f.sort();let s=Instant::now();
 let parts:Vec<(String,f64)>=thread::scope(|sc|f.chunks(f.len()/6+1).map(|c|sc.spawn(move||{let mut o=String::new();let mut ms=0.;for p in c{let id=p.file_stem().unwrap().to_str().unwrap();let im=image::open(p).unwrap().into_rgb8();let t=Instant::now();let r=run(&load(im.as_raw(),im.width()as usize,im.height()as usize));ms+=t.elapsed().as_secs_f64()*1e3;
  let(t,r)=r;let j:Vec<String>=r.iter().map(|r|format!("{{\"tone\":\"{}\",\"key\":\"{}\",\"kink\":\"{}\",\"ink\":\"{}\",\"dim\":\"{}\",\"cr\":{:.2},\"cd\":{:.2},\"ai\":{:.1},\"ad\":{:.1},\"w\":[{}]}}",match r.t{T::Dark=>"dark",T::Light=>"light",T::Vivid=>"vivid"},hex(r.key),hex(r.kink),hex(r.ink),hex(r.dim),r.cr,r.cd,r.ai,r.ad,r.w.iter().map(|c|format!("\"{}\"",hex(*c))).collect::<Vec<_>>().join(","))).collect();
  writeln!(o,"{{\"id\":{id},\"t\":{t},\"m\":[{}]}}",j.join(",")).unwrap()}(o,ms)})).collect::<Vec<_>>().into_iter().map(|h|h.join().unwrap()).collect());
 eprintln!("{} covers in {:.0} ms on 6 threads; setting and subject {:.2} ms a cover",f.len(),s.elapsed().as_secs_f64()*1e3,parts.iter().map(|p|p.1).sum::<f64>()/f.len()as f64);for p in parts{print!("{}",p.0)}}
