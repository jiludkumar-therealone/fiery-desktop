Texture2D desktop : register(t0);
Texture2D growth : register(t1);
Texture2D turbulence : register(t2);
SamplerState linearClamp : register(s0);
SamplerState linearWrap : register(s1);
cbuffer Frame : register(b0) {
    float2 pixel;
    float progress, seconds;
    float scale;
    float2 outputPixel;
    float gust;
    float travel,elapsed;
    float2 screen;
};

float4 Vertex(uint id : SV_VertexID) : SV_Position {
    return float4(id==1 ? 3 : -1, id==2 ? -3 : 1, 0, 1);
}
float4 flow(float2 p) { return turbulence.SampleLevel(linearWrap,p/512,0)-.5; }
float4 field(float2 uv) { return growth.SampleLevel(linearClamp,uv,0); }
float age(float4 g) { return progress-dot(g.rg,float2(256,1)/257); }

Texture2D columns : register(t3);
Texture2D debris : register(t4);
Texture2D instances : register(t5);
float3 bed(float x) { return debris.SampleLevel(linearClamp,float2(x,0),0).rgb; }
float cooling(float2 stamp) { return stamp.y>0 ? saturate(1-(elapsed-stamp.x)*stamp.y) : 0; }
float3 coals(float heat) {
    return float3(1.42,.46,.061)*float3(heat*(.46+.54*heat),heat*heat*heat,heat*heat*heat*heat);
}

// Trace columns upwind to their base. Long plumes shear more than the
// attached flame. The alpha channel carries the smoke from the ash bed.
float4 Heat(float4 position : SV_Position) : SV_Target {
    float2 uv=position.xy*outputPixel;
    float2 unit=pixel*scale, p=uv/unit;
    float plume=0,haze=0,light=0;
    float lean=gust*(.86+.10*sin(p.y*.012+p.x*.004+seconds*.67));
    [branch] if (progress<1) {
        [unroll] for (int i=0;i<48;i++) {
            float2 st=uv+unit*float2(-lean,1)*(i*5);
            float d=age(field(st));
            float fuel=saturate(1-abs(d-.02)*24);
            float inside=saturate(1+min(1-st.y,min(st.x,1-st.x))/unit.y*.12);
            plume=max(plume,inside*fuel*(1-i*.021));
            haze=max(haze,inside*saturate(1-abs(d-.04)*11)*(1-i*.014));
            light+=inside*fuel*(1-i*.021);
        }
    }
    float height=screen.y-p.y;
    float base=p.x-height*gust*.55;
    // Read the stamp of a single column. Interpolating timestamps with
    // empty bins would keep thin wisps alive after the pile goes cold.
    float3 heap=debris.Load(int3(clamp(int(base*unit.x*512),0,511),0,0)).rgb;
    float source=cooling(heap.yz)*saturate(heap.x*.17)*saturate(1.18-height*.0029);
    float chimney=flow(float2(base*.61,seconds*6+base*.127)).r;
    return float4(plume,haze,light*.14,source*saturate(.52+chimney*2.6));
}
float4 heatAt(float2 uv) { return columns.SampleLevel(linearClamp,uv,0); }

float4 Fire(float4 position : SV_Position) : SV_Target {
    float2 uv=position.xy*outputPixel;
    float2 unit=pixel*scale;
    float2 p=uv/unit;
    float t=seconds;
    float4 g=field(uv);
    float dt=age(g);
    float2 distortion=flow(p*.385).rg;
    float4 emb=flow(p*.92+distortion*135+float2(t*5,t*15));
    float coal=saturate((g.a-.34)*1.95);
    float pulse=saturate(.56+1.36*emb.b+.86*emb.r+.51*distortion.x);
    float glow=coal*(.27+.73*coal)*pulse;
    float blush=saturate(.9*emb.b+distortion.y+.24);
    float3 ash=float3(.026,.024,.029)+g.b*g.b*float3(.189,.165,.145);
    ash+=float3(1.19,.222,.018)*glow+float3(.32,.183,.036)*glow*glow;
    ash+=float3(.315,.06,.007)*blush*blush*(.42+g.a);
    float4 local=heatAt(uv);
    float2 s=p+float2(-travel*67,t*74)+distortion*43;
    s.x+=24*sin(s.y*.013+s.x*.002+t*.45);
    float4 curl=flow(s*float2(.98,.74));
    float4 trail=flow(s*float2(2.1,1.14)+float2(-travel*22,t*31)+curl.rg*119);
    float4 vapor=flow(s*float2(3.6,1.65)+curl.gr*124+trail.rg*66);
    float ribbon=abs(trail.r+.46*curl.g+.26*vapor.g);
    float wisp=(.23+.49*saturate(1-ribbon*4.3)+.28*saturate(1-ribbon*15))
                  *saturate(.45+curl.b*1.6+trail.b+vapor.r*.53);
    float4 smokeBase=heatAt(uv+unit*float2(curl.r*136+trail.r*57,trail.g*49));
    float smoke=wisp*(smokeBase.a*1.19+.17*saturate(dt*9)*saturate(1-dt*2.8));
    float3 fog=float3(.596,.58,.575);
    float height=screen.y-p.y;
    // Each four-pixel layer carries its own time and cooling rate.
    [branch] if (height<320) {
        float3 heap=bed(uv.x);
        float4 rubble=flow(p*float2(5.2,8.4));
        float fill=saturate(heap.x-height+heap.x*.035*rubble.r+min(heap.x,4)*rubble.a);
        if (fill>0) {
            int z=clamp(int((height+rubble.g*5)*.25),0,79);
            float2 stamp=debris.Load(int3(min(511,int(uv.x*512)),1+z,0)).rg;
            float hotBed=cooling(stamp.y>0?stamp:heap.yz);
            float flakes=saturate(.25+g.b*.64+.62*rubble.g+.57*rubble.a);
            float seam=saturate(.49+1.13*rubble.b+1.27*rubble.r+.55*emb.b);
            float3 cooled=lerp(float3(.085,.078,.072),float3(.91,.89,.84),flakes*flakes);
            float3 bedColor=lerp(.041+flakes*.14,cooled,saturate((.46-hotBed)*2.5));
            bedColor+=coals(hotBed)*(.23+seam*1.45+g.a*.65);
            bedColor+=float3(.49,.086,.012)*saturate((seam+g.a+emb.b-2.08)*4);
            return float4(lerp(ash,bedColor,fill),hotBed);
        }
    }
    [branch] if (progress>=1) return float4(lerp(ash,fog,saturate(smoke)),glow);

    float lod=max(0,log2(max(outputPixel.x/pixel.x,outputPixel.y/pixel.y)));
    float ramp=smoothstep(0,.032,progress)*(1-smoothstep(.92,.991,progress));
    // Large eddies lift the flame. Finer folds accelerate through them.
    float2 advect=p+float2(-travel*151,t*162);
    float4 wind=flow(advect*float2(1.18,.79));
    float4 eddy=flow(advect*float2(2.52,1.24)+float2(-travel*31,t*39)+wind.rg*40);
    float drift=wind.r*69+wind.b*36+eddy.g*24;
    float2 shiftAir=unit*float2(drift*.53,wind.g*34);
    float3 air=heatAt(uv+shiftAir).rgb;
    float3 side=heatAt(uv+shiftAir+unit*float2(9,4)).rgb+heatAt(uv+shiftAir-unit*float2(9,4)).rgb;
    float plume=air.r*.52+side.r*.18+local.r*.12;
    float haze=max(local.g,air.g*.6+side.g*.2);
    float warmth=saturate(1-abs(dt-.016)*7);
    float aura=heatAt(uv+unit*float2(-33,18)).g+heatAt(uv+unit*float2(33,18)).g
              +heatAt(uv+unit*float2(0,-49)).g;
    warmth=max(warmth,.31*aura);
    float influence=max(warmth,haze);
    [branch] if (influence==0 || progress==0)
        return float4(lerp(dt>0?ash:desktop.SampleLevel(linearClamp,uv,lod).rgb,fog,saturate(smoke)),dt>0?glow:0);

    float2 shift=unit*(wind.ga*8+eddy.rg*13)*influence*ramp;
    float3 paper=desktop.SampleLevel(linearClamp,uv+shift,lod).rgb;
    float4 grain=flow(p*4.1);
    float burn=dt+.027*grain.r+.012*grain.a+.012*(g.a-.35);
    float scorch=smoothstep(-.081,.001,burn)*smoothstep(0,.025,progress);
    paper=paper*lerp(1,float3(.38,.14,.04),scorch)+float3(.135,.052,.008)*scorch;
    float3 color=lerp(paper,ash,smoothstep(-.013,-.002,burn)*smoothstep(0,.018,progress));
    float hot=saturate(1-abs(burn+.002)*124);
    float cinder=saturate(1-abs(burn-.038)*9)*saturate(g.a*2.05+.73*emb.r-.44);
    float flicker=saturate(.61+wind.g*.67+eddy.r*.49);
    color+=ramp*(float3(1,.275,.054)*(hot*.86+cinder*(.57+flicker))+float3(.23,.51,.32)*hot*hot);
    color+=ramp*float3(.29,.091,.025)*flicker*(warmth*warmth+.2*haze+.25*air.b+.17*aura);

    // Two independently advected reaction zones. Pinch off narrow tips
    // where oxygen mixes in, letting hot pockets lift clear of their roots.
    float2 lift=advect;
    lift.x+=sign(gust)*.115*lift.y+10*wind.a+6*eddy.g;
    float2 q=lift*float2(3.38,1.17)+float2(0,t*37)+wind.rg*61+eddy.rg*23;
    float4 flame=flow(q);
    float4 filament=flow(q*1.91+flame.gr*29+float2(-travel*45,t*116));
    float2 back=p+float2(-travel*119,t*126);
    back.x+=sign(gust)*.108*back.y;
    float4 veil=flow(back*float2(2.4,.91)+wind.gr*52-eddy.rg*18);
    float fuel=plume*(.84+.66*wind.g+.39*wind.b+.42*eddy.r);
    float front=fuel+(.83*flame.r+.36*flame.g+.3*filament.g+.1*filament.a)*sqrt(plume)-.61;
    float rear=plume*(.67+.47*wind.r+.58*veil.g)+.53*veil.r+.18*eddy.g-.57;
    float ridge=1-saturate(abs(flame.g+.35*filament.r+.28*eddy.g)*6.3);
    float heat=saturate(.05+front*1.53+.24*ridge*ridge+.29*filament.r+.41*(plume-.75));
    float alpha=smoothstep(-.134,.174,front)*ramp*(.81+.19*ridge);
    float mantle=smoothstep(-.13,.21,rear)*ramp;
    float3 fire=lerp(float3(.78,.122,.036),float3(1.06,.635,.185),smoothstep(-.07,.54,heat));
    fire=lerp(fire,float3(1,.966,.84),smoothstep(.39,.95,heat));
    float3 behind=lerp(float3(.72,.107,.031),float3(1,.62,.28),saturate(.13+rear*1.75));
    color=lerp(color,behind,mantle*.83);
    color=lerp(color,fire,alpha);
    float root=(1-smoothstep(0,.024,abs(burn-.007)))*saturate(.32+flame.b*1.67+eddy.g*.55)*ramp;
    color=lerp(color,lerp(float3(.41,.61,.91),float3(1,.975,.95),saturate(hot+.23)),root*.84);
    smoke+=wisp*(.50*haze+.36*smokeBase.g)*ramp;
    color=lerp(color,fog,saturate(smoke)*(1-max(alpha,mantle)));
    float emission=max(max(alpha*(.5+heat),.56*mantle),ramp*(hot+cinder*.6));
    return float4(color,max(emission,glow*saturate(dt*120)));
}

// Keep the emission mask separate from bright desktop whites. Gather a
// 4x4 footprint, then spread its light over two radii at quarter resolution.
float3 radiance(float2 uv) {
    float4 c=heatAt(uv);
    return c.rgb*c.a*saturate((c.r-c.b)*2.5);
}
float4 Extract(float4 position : SV_Position) : SV_Target {
    float2 uv=position.xy*outputPixel;
    float2 d=outputPixel*.25;
    return float4(.25*(radiance(uv-d)+radiance(uv+d)+radiance(uv+float2(d.x,-d.y))+radiance(uv+float2(-d.x,d.y))),1);
}
float4 Blur(float4 position : SV_Position) : SV_Target {
    float2 uv=position.xy*outputPixel;
    float3 light=heatAt(uv).rgb*.12;
    [unroll] for (int i=0;i<12;i++) {
        float a=2.39996*i;
        float2 d=outputPixel*float2(cos(a),sin(a));
        light+=heatAt(uv+d*(.85+i*.2)).rgb*.045;
        light+=heatAt(uv+d*(3.5+i*.52)).rgb*.028;
    }
    return float4(light,1);
}
Texture2D scene : register(t6);
float4 Composite(float4 position : SV_Position) : SV_Target {
    float3 c=scene.Load(int3(position.xy,0)).rgb;
    float3 bloom=heatAt(position.xy*outputPixel).rgb;
    return float4(c+(1-c)*bloom*float3(.59,.51,.37),1);
}

struct Sprite {
    float4 pos : SV_Position;
    float2 uv : TEXCOORD0;
    nointerpolation float3 material : TEXCOORD1;
};
Sprite ParticleVertex(uint id : SV_VertexID) {
    uint index=id/6, k=id%6;
    float4 body=instances.Load(int3(0,index,0));
    float4 style=instances.Load(int3(1,index,0));
    Sprite o;
    o.uv=float2(k==1 || k==4 || k==5?1:-1,k==2 || k==3 || k==5?1:-1);
    float2 p=body.xy+body.zw*o.uv.x+float2(-body.w,body.z)*style.x*o.uv.y;
    o.pos=float4((p/screen*2-1)*float2(1,-1),0,1);
    o.material=style.yzw;
    return o;
}
float4 Particle(Sprite input) : SV_Target {
    float2 p=input.uv;
    float temp=input.material.x,id=input.material.y;
    float r=dot(p,p);
    if (input.material.z<.5) {
        float d=dot(p*float2(.71,1),p*float2(.71,1));
        float core=saturate(1-d*24);
        float3 fire=lerp(float3(.75,.026,.003),float3(1.57,.44,.039),saturate(temp*2));
        fire+=float3(.47,.73,.49)*smoothstep(.62,.99,temp);
        return float4((fire*core*1.38+float3(.52,.112,.016)*exp2(-6*r))*saturate(temp*4),0);
    }
    bool landed=input.material.z>1.5;
    float2 samplePos=id*float2(768,1542)+p*float2(26,21);
    float4 n=flow(samplePos);
    float4 fine=flow(samplePos*3.7);
    float d=max(abs(p.x)*.88+abs(p.y+.22*p.x)*.53,abs(p.y-.24*p.x));
    d+=n.g*.43+fine.a*.195;
    float cover=saturate((.82-d)*10);
    float rim=saturate(1-abs(d-.747)*11);
    float crease=saturate(1-abs(n.r+.23*fine.g)*12);
    float light=saturate(.34+n.b*.86+fine.a*.74+n.g*.72);
    // A folded, broken surface catches pale highlights as the carbon
    // oxidizes. Coals glow through the split faces and along torn edges.
    float ash=landed ? input.material.z-2 : 0;
    float fold=smoothstep(-.055,.055,n.r+.23*fine.g);
    float lit=saturate(.41+.74*n.b+.40*fine.a+.47*n.g-.22*p.y+.19*fold);
    float3 cooled=float3(.16,.149,.14)+float3(.76,.75,.73)*lit*lit;
    cooled+=float3(.31,.31,.30)*crease*lit+.13*rim*light;
    float3 charred=lerp(.025+light*.14,cooled,ash);
    float pulse=.89+.11*sin(seconds*3.7+id*83);
    float ember=saturate(.52+n.r*1.61+fine.b*1.18);
    float face=(.065+.61*ember*ember+rim*(.38+1.18*ember)+.74*crease)*pulse;
    charred+=coals(temp)*face;
    charred+=float3(.46,.32,.11)*saturate(ember+rim+fine.a-1.7)*temp*temp;
    charred+=float3(.58,.091,.009)*saturate((id-.92)*13)*ember*crease*ash*pulse;
    float3 halo=coals(temp)*(.052+.24*ember)*exp2(-27*(d-.74)*(d-.74));
    return float4(charred*cover+halo,cover);
}
