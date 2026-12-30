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
    float reserved;
};

float4 Vertex(uint id : SV_VertexID) : SV_Position {
    return float4(id==1 ? 3 : -1, id==2 ? -3 : 1, 0, 1);
}
float4 flow(float2 p) { return turbulence.SampleLevel(linearWrap,p/512,0)-.5; }
float4 field(float2 uv) { return growth.SampleLevel(linearClamp,uv,0); }
float age(float4 g) { return progress-dot(g.rg,float2(256,1)/257); }

Texture2D columns : register(t3);
// Integrate a vertical column on a reduced grid. Store local illumination,
// plume potential and a taller, less dense layer for distortion and smoke.
float4 Heat(float4 position : SV_Position) : SV_Target {
    float2 uv=position.xy*outputPixel;
    float2 unit=pixel*scale;
    float plume=0,haze=0,light=0;
    [unroll] for (int i=0;i<48;i++) {
        float2 st=uv+unit*float2(0,i*5);
        float d=age(field(st));
        float fuel=saturate(1-abs(d-.02)*24);
        float inside=saturate(1+(1-st.y)/unit.y*.12);
        plume=max(plume,inside*fuel*(1-i*.021));
        haze=max(haze,inside*saturate(1-abs(d-.04)*11)*(1-i*.016));
        light+=inside*fuel*(1-i*.021);
    }
    return float4(plume,haze,light*.14,1);
}
float3 heatAt(float2 uv) { return columns.SampleLevel(linearClamp,uv,0).rgb; }

// Intermittent hot flecks carried up by the draft. The cell hash controls
// both the position within the cell and its short incandescent lifetime.
float sparks(float2 p,float t,float drift) {
    float2 pos=(p+float2(drift*.58,t*206))/float2(35,57);
    float2 id=floor(pos);
    float3 a=frac(id.xyx*float3(.1031,.103,.0973));
    a+=dot(a,a.yzx+33.33);
    float3 rnd=frac((a.xxy+a.yzz)*a.zyx);
    float2 r=(frac(pos)-.13-.74*rnd.xy)*float2(27,24);
    return saturate(1-dot(r,r))*saturate((rnd.z-.64)*4);
}

float4 Fire(float4 position : SV_Position) : SV_Target {
    float2 uv=position.xy*outputPixel;
    float2 unit=pixel*scale;
    float2 p=uv/unit;
    float t=seconds;
    float4 g=field(uv);
    float dt=age(g);
    float4 emb=flow(p*1.7+float2(t*5,t*16));
    float coal=saturate((g.a+.36*emb.b-.645)*3.2);
    float3 ash=float3(.009,.008,.011)+g.b*g.b*float3(.089,.081,.076);
    ash+=float3(.63,.105,.012)*coal*coal*saturate(.42+1.4*emb.r+.8*emb.b);
    float4 curl=flow(p*float2(1.3,.84)+float2(t*12,t*53));
    float4 trail=flow(p*float2(2.7,1.14)+float2(-t*8,t*93)+curl.rg*83);
    float wisp=saturate((curl.b+trail.r*.54-.29)*3)*saturate((trail.g+.2)*2);
    ash+=float3(.11,.105,.099)*wisp;
    ash+=float3(.084,.012,.001)*saturate((emb.b-.17)*3)*saturate(.34+emb.r+g.a);
    [branch] if (progress>=1) return float4(ash,1);

    float lod=max(0,log2(max(outputPixel.x/pixel.x,outputPixel.y/pixel.y)));
    float ramp=smoothstep(0,.032,progress)*(1-smoothstep(.92,.991,progress));
    // Follow the plume down through moving air to fuel on the surface.
    float4 wind=flow(p*float2(1.55,.93)+float2(t*17,t*153));
    float4 eddy=flow(p*float2(3.1,1.68)+float2(-t*22,t*313)+wind.rg*47);
    float drift=wind.r*84+wind.b*48+eddy.g*27;
    float3 local=heatAt(uv);
    float3 air=heatAt(uv+unit*float2(drift*.57,wind.g*29));
    float3 side=heatAt(uv+unit*float2(drift*.57+9,4))+heatAt(uv+unit*float2(drift*.57-9,-4));
    float plume=air.r*.52+side.r*.18+local.r*.12;
    float haze=max(local.g,air.g*.6+side.g*.2);
    float warmth=saturate(1-abs(dt-.016)*7);
    float aura=heatAt(uv+unit*float2(-33,18)).g+heatAt(uv+unit*float2(33,18)).g
              +heatAt(uv+unit*float2(0,-49)).g;
    warmth=max(warmth,.31*aura);
    float influence=max(warmth,haze);
    [branch] if (influence==0 || progress==0)
        return dt>0?float4(ash,1):float4(desktop.SampleLevel(linearClamp,uv,lod).rgb,1);

    float2 shift=unit*(wind.ga*8+eddy.rg*13)*influence*ramp;
    float3 paper=desktop.SampleLevel(linearClamp,uv+shift,lod).rgb;
    float4 grain=flow(p*4.1);
    float burn=dt+.027*grain.r+.012*grain.a+.012*(g.a-.35);
    float scorch=smoothstep(-.081,.001,burn)*smoothstep(0,.025,progress);
    paper=paper*lerp(1,float3(.38,.14,.04),scorch)+float3(.135,.052,.008)*scorch;
    float3 color=lerp(paper,ash,smoothstep(-.013,-.002,burn)*smoothstep(0,.018,progress));
    float hot=saturate(1-abs(burn+.002)*109);
    float cinder=saturate(1-abs(burn-.035)*11)*saturate(g.a*1.95+.65*emb.r-.43);
    float flicker=saturate(.69+wind.g*.58+eddy.r*.42);
    color+=ramp*(float3(1,.19,.015)*(hot*.98+cinder*(.5+flicker))+float3(.52,.79,.27)*hot*hot);
    color+=ramp*float3(.51,.136,.023)*flicker*(warmth*warmth+.16*haze+.27*air.b+.22*aura);

    // Buoyant layers move at different velocities. Warp finer ridges by
    // the slower eddies, then integrate their emission through a soft veil.
    float2 q=p*float2(4.8,1.72)+float2(0,t*405)+wind.rg*91+eddy.rg*36;
    float4 flame=flow(q);
    float4 filament=flow(q*1.83+flame.gr*37+float2(t*26,t*131));
    float density=plume*(.92+.89*wind.g+.57*wind.b+.73*eddy.r);
    float folds=.54*flame.r+.31*flame.g+.28*filament.g+.12*filament.a;
    float f=density+folds*sqrt(plume)-.42;
    float sheet=saturate(.9-abs(flame.g+.38*filament.r)*5);
    float heat=saturate(f*1.14+sheet*.17);
    float alpha=smoothstep(-.145,.27,f)*ramp*(1-.36*hot);
    float3 fire=float3(1.13,.114,.006)+heat*float3(.39,1.05,.16)+heat*heat*float3(0,.12,.47);
    color=lerp(color,fire,alpha);
    color+=float3(.58,.135,.018)*ramp*saturate(f+.42);
    float smoke=saturate((wind.g+eddy.b*.56+.24*filament.g-.12)*2);
    color=lerp(color,float3(.43,.395,.37),(.21*smoke+.24*wisp)*haze*ramp*(1-alpha));
    color+=float3(2.7,1.28,.43)*sparks(p,t,drift)*haze*ramp;
    return float4(color,1);
}