#version 300 es
precision highp float;
in vec3 localPos;
in float contact;
in vec3 normalV;
in vec4 colorV;
in float joint;
uniform sampler2D finish;
uniform float goldSweep;
out vec4 pixel;

float shadow(vec2 p,vec2 origin,vec2 radius){
  vec2 q=(p-origin)/radius;
  return 1.-smoothstep(.15,1.,dot(q,q));
}
float cube(float x){return x*x*x;}

// The iris is lit from below, through the cornea. Keep specular reflections
// in the camera frame while the pupil follows the gaze and the eyelid.
vec3 eye(vec3 n,float material){
  float edge=1.-clamp(-n.y,0.,1.);
  float lower=smoothstep(-.017,.215,-localPos.z);
  vec3 iris=mix(vec3(.104,.040,.030),vec3(.735,.34,.128),lower);
  vec3 pupil=mix(vec3(.058,.023,.039),vec3(.15,.052,.025),lower);
  vec3 glass=material==3. ? iris : pupil;
  glass*=1.-.56*edge;
  float sky=smoothstep(.03,.28,n.z);
  glass+=vec3(.098,.089,.102)*sky;
  float softbox=max(0.,dot(n,vec3(-.26,-.906,.33)));
  glass+=vec3(.32,.276,.23)*pow(softbox,34.);
  glass+=vec3(.125,.152,.151)*pow(max(0.,dot(n,vec3(.59,-.76,.266))),72.);
  glass+=vec3(.68,.415,.173)*shadow(localPos.xz,vec2(.041,-.131),vec2(.097,.024))*.30;
  return glass+vec3(.10,.076,.064)*cube(edge);
}

// Antialias the running stitch and fade it out when one stitch gets too small.
float thread(float distanceToSeam,float along,float spacing){
  vec2 uv=vec2(along/spacing,distanceToSeam/.019);
  vec2 aa=fwidth(uv);
  vec2 d=vec2(abs(fract(uv.x)-.5),abs(uv.y));
  vec2 cover=1.-smoothstep(vec2(.26,.39)-aa*.5,vec2(.31,.52)+aa*.5,d);
  return cover.x*cover.y*(1.-smoothstep(.19,.46,aa.x));
}

void main(){
  vec3 n=normalize(normalV);
  vec3 albedo=colorV.rgb;
  float material=floor(colorV.a+.5);
  vec2 p=vec2(abs(localPos.x),localPos.z);
  float occlusion=contact;
  float gloss=.015;
  float shine=24.;
  float fuzz=0.;
  float grainAmount=0.;
  float nv=clamp(-n.y,0.,1.);

  // The nap fans out from the nose. Model coordinates keep each tuft
  // attached to the skin. Mipmaps filter the two scales on smaller screens.
  vec2 uv=localPos.xz+localPos.y*vec2(.14,.28);
  uv.x-=.31*localPos.x*localPos.z;
  if(joint>=12.)uv=localPos.xy+vec2(0.,joint*.12);
  float grain=texture(finish,uv*vec2(1.37,.35)).r-.5;
  float fine=texture(finish,uv*vec2(2.07,1.59)+vec2(.29,.51)).r-.5;

  if(material==1.) {
    // Chestnut crown and warm ivory cheeks with a feathery boundary.
    float h=localPos.z-.111*p.x*p.x+.016*sin(7.*p.x)+.026*grain+.008*fine;
    vec3 cream=mix(vec3(.983,.732,.493),vec3(1.,.853,.645),smoothstep(-1.35,-.32,p.y));
    vec3 crown=mix(vec3(.471,.211,.106),vec3(.710,.357,.162),smoothstep(-.15,1.24,p.y));
    crown+=vec3(.073,.035,.01)*shadow(p,vec2(.44,.57),vec2(.89,.68));
    albedo=mix(cream,crown,smoothstep(-.145,-.101,h));
    albedo+=vec3(.088,-.078,-.059)*shadow(p,vec2(.978,-.34),vec2(.387,.228));
    occlusion*=1.-.39*shadow(p,vec2(.634,.13),vec2(.391,.367))
                 -.12*shadow(p,vec2(.638,.458),vec2(.31,.108));
    occlusion*=1.-.37*shadow(p,vec2(.36,-.286),vec2(.564,.382))
                 -.25*shadow(p,vec2(.0,-.478),vec2(.532,.376));
    occlusion*=1.-.19*shadow(p,vec2(1.115,.58),vec2(.32,.33));
    fuzz=1.;
    grainAmount=.135;
  } else if(material==2.) {
    occlusion*=1.-.41*shadow(p,vec2(0.,-.13),vec2(.353,.195))
                 -.19*shadow(p,vec2(.012,-.31),vec2(.071,.23));
    albedo=mix(vec3(.986,.753,.531),vec3(1.,.915,.748),smoothstep(-.5,-.05,p.y));
    fuzz=.63;grainAmount=.105;
  } else if(material==0. || material==14.) {
    if(joint<.5) {
      occlusion*=1.-.45*shadow(p,vec2(.14,-.618),vec2(1.25,.601))
                   -.22*shadow(p,vec2(.742,-.952),vec2(.322,.594));
    } else if(joint<1.5) {
      occlusion*=1.-.34*shadow(p,vec2(1.08,.61),vec2(.374,.33));
      // Shade the inside of the ear where the outer fold curls over it.
      if(p.x>.81)occlusion*=1.-.37*shadow(p,vec2(1.21,.766),vec2(.241,.149));
    } else if(joint<11.5) {
      occlusion*=.81+.19*smoothstep(-.14,.36,localPos.z);
    }
    fuzz=.96;grainAmount=.138;
  } else if(material==3. || material==4.){
    pixel=vec4(eye(n,material)*contact,1.);return;
  } else if(material==5.){
    pixel=vec4(vec3(1.,1.,.976)*contact,1.);return;
  } else if(material==6.){
    gloss=.23;shine=35.;grainAmount=.095;
    if(joint<1.5){
      albedo=mix(vec3(.14,.047,.067),vec3(.365,.15,.130),smoothstep(-.19,.13,p.y));
      albedo+=vec3(.235,.212,.179)*shadow(localPos.xz,vec2(-.099,.039),vec2(.060,.017));
      gloss=.205;shine=18.;
    }
  } else if(material==7. || material==8.){
    occlusion*=.45+.55*smoothstep(.04,.175,-p.y);
    gloss=material==8. ? .093 : .0;
    shine=19.;
  } else if(material==9. || material==10.){
    grainAmount=.115;
    fuzz=.31;
    if(material==9.) {
      occlusion*=1.-.38*shadow(p,vec2(.57,-.787),vec2(.81,.324))
                   -.35*shadow(p,vec2(.64,-1.126),vec2(.176,.167))
                   -.23*shadow(p,vec2(.08,-1.192),vec2(.676,.09));
      float stitch=thread(p.y+1.255+.15*p.x*p.x,localPos.x,.083);
      albedo=mix(albedo,vec3(.63,.874,.628),stitch*.80*smoothstep(.63,.82,-localPos.y));
    }else if(joint<.5){
      occlusion*=1.-.49*shadow(p,vec2(.0,-.368),vec2(.957,.34))
                   -.39*shadow(localPos.xz,vec2(.816,-.58),vec2(.36,.273));
      float seam=p.y+.764-.213*p.x*p.x;
      float stitch=thread(seam,localPos.x,.089);
      albedo=mix(albedo,vec3(1.,.878,.505),stitch*.83*smoothstep(.56,.72,-localPos.y));
    }
  } else if(material==12. && joint<.5) {
    // Leaf embroidery in the apron.
    float vein=abs(p.x-.74*(p.y+1.575));
    albedo=mix(albedo,vec3(.86,.53,.105),.6*(1.-smoothstep(.002,.012,vein)));
  } else if(material>=15.) {
    gloss=.66;shine=material==16. ? 39. : 21.;
    albedo+=vec3(.05,.045,.015)*sin(9.*localPos.x);
  } else if(material==11.) {
    gloss=.49;shine=17.;
    if(joint<.5){
      float ring=length(p-vec2(.64,-1.092));
      albedo*=1.-.45*shadow(vec2(ring,0.),vec2(.067,0.),vec2(.013,1.));
    }
  } else if(material==13.) {
    occlusion*=.65;
    if(joint<4.5)albedo*=.58;
  }

  albedo*=1.+grainAmount*(grain+.56*fine);
  float key=max(dot(n,vec3(-.506,-.621,.598)),0.);
  float fill=max(dot(n,vec3(.78,-.52,.343)),0.);
  float rimR=max(dot(n,vec3(.63,.53,.564)),0.);
  float rimL=max(dot(n,vec3(-.84,.456,.291)),0.);
  vec3 ambient=vec3(.568,.489,.476)+vec3(.14,.178,.169)*(.5+.5*n.z);
  vec3 diffuse=ambient+vec3(.401,.397,.379)*key+vec3(.235,.267,.30)*fill;
  vec3 finalColor=albedo*diffuse*occlusion;
  float edge=1.-nv;
  finalColor+=vec3(.88,.52,.281)*edge*edge*fuzz*(.19+.23*key);
  float spec=pow(max(0.,dot(n,vec3(-.29,-.89,.351))),shine);
  float spec2=pow(max(0.,dot(n,vec3(.62,-.764,.178))),shine*1.35);
  finalColor+=gloss*(spec+.55*spec2)*vec3(1.,.948,.888);
  finalColor+=(vec3(1.,.839,.645)*cube(rimR)+vec3(.94,.735,.462)*cube(rimL)*rimL*.83)*(.55+.47*fuzz);
  finalColor+=cube(edge)*(.042+.133*fuzz)*vec3(.95,.816,.627);
  if(material==15. || material==16. || (joint==36. && goldSweep>0.)){
    float band=localPos.x-.39*localPos.z-mix(-.88,.82,goldSweep);
    float spot=exp(-92.*band*band)+.41*exp(-630.*band*band);
    finalColor+=vec3(.39,.30,.15)*spot*(.32+.68*nv);
  }
  pixel=vec4(finalColor,1.);
}
