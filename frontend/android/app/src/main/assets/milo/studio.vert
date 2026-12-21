#version 300 es
precision highp float;
in vec3 position;
in vec3 normal;
in vec4 color;
in float bone;
uniform vec3 regalia;
uniform vec4 joints[126];
out vec3 localPos;
out vec3 worldPos;
out vec3 normalV;
out vec4 colorV;
out float joint;
void main(){
  int i=int(bone)*3;
  vec4 a=joints[i], b=joints[i+1], c=joints[i+2];
  vec4 p=vec4(position,1.);
  vec3 norm=normal;
  if(bone==39.){
    float toolIndex=regalia.z;
    if(color.a>22.5 && toolIndex>1.5){
      float a=toolIndex-2.;
      mat2 turn=mat2(cos(a),sin(a),-sin(a),cos(a));
      vec2 pivot=vec2(0.,-.62);
      p.xz=turn*(p.xz-pivot)+pivot;
      norm.xz=turn*norm.xz;
    }
    if(color.a>19.5)p.xyz*=step(1.5,toolIndex);
    else if(color.a>16.5)p.xyz*=float(toolIndex==1.);
    else p.xyz*=float(toolIndex==0.);
  }else if(color.a>14.5){
    float angle=.23+regalia.y*.54;
    mat2 tilt=mat2(cos(angle),sin(angle),-sin(angle),cos(angle));
    p.xz=tilt*p.xz;
    norm.xz=tilt*norm.xz;
    p.xyz=p.xyz*regalia.x+vec3(-.33,-.433,1.004+regalia.y);
  }
  vec3 world=vec3(dot(a,p),dot(b,p),dot(c,p));
  normalV=normalize(vec3(dot(a.xyz,norm),dot(b.xyz,norm),dot(c.xyz,norm)));
  localPos=position;
  worldPos=world;
  joint=bone;
  colorV=color;
  // Camera follows the crown, leaving space for the tips as it settles.
  gl_Position=vec4(world.x/2.775,(world.z-.288-.205*regalia.x+.01157*world.y)/2.22,world.y*.28,1.);
}