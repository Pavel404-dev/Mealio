#version 300 es
precision highp float;
in vec3 localPos;
in vec3 worldPos;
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
void main(){
  vec3 n=normalize(normalV);
  vec3 albedo=colorV.rgb;
  float material=floor(colorV.a+.5);
  vec2 p=vec2(abs(localPos.x),localPos.z);
  float occlusion=1.;
  float gloss=.025;
  float shine=24.;
  float fuzz=0.;
  float grainAmount=0.;
  float nv=max(-n.y,0.);
  if(material==1.) {
    // The cream mask and the contact shadows move with the face.
    float h=localPos.z-.111*p.x*p.x+.016*sin(7.*p.x);
    vec3 cream=mix(vec3(.975,.712,.465),vec3(1.,.865,.674),smoothstep(-1.32,-.33,localPos.z));
    vec3 crown=mix(vec3(.551,.266,.131),vec3(.699,.38,.182),smoothstep(.06,1.22,localPos.z));
    albedo=mix(cream,crown,smoothstep(-.166,-.082,h));
    occlusion-=.28*shadow(p,vec2(.634,.13),vec2(.375,.356));
    occlusion-=.11*shadow(p,vec2(.638,.458),vec2(.31,.123));
    occlusion-=.29*shadow(p,vec2(.34,-.282),vec2(.58,.387));
    occlusion-=.21*shadow(p,vec2(0.,-.45),vec2(.563,.423));
    occlusion-=.11*shadow(p,vec2(1.115,.58),vec2(.32,.33));
    fuzz=1.;
    grainAmount=.105;
  } else if(material==2.) {
    occlusion-=.28*shadow(p,vec2(0.,-.134),vec2(.366,.185));
    occlusion-=.14*shadow(p,vec2(.012,-.31),vec2(.097,.28));
    fuzz=.58;grainAmount=.074;
  } else if(material==0. || material==14.) {
    if(joint<.5) {
      occlusion-=.30*shadow(p,vec2(.14,-.628),vec2(1.25,.592));
      occlusion-=.16*shadow(p,vec2(.742,-.952),vec2(.322,.594));
    } else if(joint<1.5) {
      occlusion-=.22*shadow(p,vec2(1.08,.61),vec2(.374,.33));
    }
    fuzz=.96;grainAmount=.096;
  } else if(material==3. || material==4.){
    gloss=.33;shine=52.;
    occlusion=.81+.19*smoothstep(-.12,.1,-localPos.z);
    if(material==3.)albedo*=.64+.91*smoothstep(.04,.21,-localPos.z);
  } else if(material==5.){
    pixel=vec4(1.,1.,.976,1.);return;
  } else if(material==6.){
    gloss=.19;shine=27.;grainAmount=.132;
  } else if(material==7. || material==8.){
    gloss=.01;occlusion=.55+.46*smoothstep(.0,.177,-localPos.z);
  } else if(material==9. || material==10.){
    grainAmount=.108;
    fuzz=.33;
    if(material==9.) {
      occlusion-=.32*shadow(p,vec2(.57,-.787),vec2(.81,.324));
      occlusion-=.21*shadow(p,vec2(.64,-1.126),vec2(.17,.18));
      occlusion-=.15*shadow(p,vec2(.08,-1.192),vec2(.676,.09));
    }else if(joint<.5){
      occlusion-=.31*shadow(p,vec2(.0,-.331),vec2(.957,.34));
      occlusion-=.29*shadow(localPos.xz,vec2(.801,-.58),vec2(.36,.273));
    }
  } else if(material>=15.) {
    gloss=.66;shine=material==16.?39.:21.;
    albedo+=vec3(.05,.045,.015)*sin(9.*localPos.x);
  } else if(material==11.) {
    gloss=.47;shine=13.;
  } else if(material==13.) {
    occlusion=.78;
  }
  // Coordinates for the surface detail are fixed to the model, not the display.
  vec2 uv=localPos.xz+localPos.y*vec2(.18,.29);
  uv.x-=.33*localPos.x*localPos.z;
  if(joint>=12.)uv=localPos.xy+vec2(0.,joint*.12);
  float grain=texture(finish,uv*vec2(1.44,.563)).r-.5;
  float fine=texture(finish,uv*2.08).r-.5;
  albedo*=1.+grainAmount*(grain+.72*fine);
  vec3 key=vec3(-.506,-.621,.598);
  float mainLight=max(dot(n,key),0.);
  float fill=max(dot(n,vec3(.78,-.52,.343)),0.);
  float rimR=max(dot(n,vec3(.63,.53,.564)),0.);
  float rimL=max(dot(n,vec3(-.84,.456,.291)),0.);
  float rim=pow(rimR,3.)+.77*pow(rimL,4.);
  vec3 ambient=vec3(.627,.553,.52)+vec3(.087,.112,.12)*(.5+.5*n.z);
  vec3 diffuse=ambient+vec3(.355,.353,.35)*mainLight+vec3(.216,.24,.254)*fill;
  vec3 finalColor=albedo*diffuse*occlusion;
  float velvet=pow(1.-nv,1.9)*(.29+.26*mainLight);
  finalColor+=vec3(.91,.69,.49)*velvet*fuzz*.41;
  if(material==1.){
    finalColor+=vec3(.049,.023,.017)*shadow(p,vec2(.806,-.37),vec2(.41,.19));
  }
  float spec=pow(max(0.,dot(n,vec3(-.29,-.89,.351))),shine);
  float spec2=pow(max(0.,dot(n,vec3(.62,-.764,.178))),shine*1.35);
  finalColor+=gloss*(spec+.6*spec2)*vec3(1.,.948,.888);
  finalColor+=vec3(1.,.812,.592)*rim*(.58+.378*fuzz);
  finalColor+=pow(1.-nv,3.)*(.057+.14*fuzz)*vec3(.95,.816,.627);
  if(material==3.||material==4.){
    finalColor+=vec3(.19,.178,.174)*smoothstep(.02,.20,localPos.z);
  }
  if(material==15. || material==16. || (joint==36. && goldSweep>0.)){
    // A soft key light travels across the gold and the inset stones only.
    float band=localPos.x-.39*localPos.z-mix(-.88,.82,goldSweep);
    float spot=exp(-92.*band*band)+.41*exp(-630.*band*band);
    finalColor+=vec3(.39,.30,.15)*spot*(.32+.68*nv);
  }
  pixel=vec4(finalColor,1.);
}