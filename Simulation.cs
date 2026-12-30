using System;
using System.Collections.Generic;
using System.Drawing;

namespace FieryDesktop
{
    // Immutable ignition schedule. The mixer and renderer advance independent
    // cursors so queued PCM can run ahead without racing the drawing thread.
    internal sealed class Burn
    {
        public const int Hz=60;
        public struct Origin {
            public int tick, count;
            public float x,y;
        }
        public readonly Origin[] Events;
        public readonly float Width,Height;
        public readonly int Seed,Duration;
        public readonly Growth Map;
        readonly double phase;
        public readonly int Direction;
        public Burn(Size size,byte[] field,Growth map,int seed,int duration) {
            Map=map; Seed=seed; Duration=duration;
            float scale=(float)Math.Sqrt(size.Width*(double)size.Height/2073600);
            Width=size.Width/scale; Height=size.Height/scale;
            Random rng=new Random(seed^0x7ab12);
            phase=rng.NextDouble()*Math.PI*2;
            Direction=(seed&1)==0?1:-1;
            var events=new List<Origin>();
            // Sample the exact 16-bit arrival field. Flakes detach behind the
            // bright rim. Sparks are released in localized showers on the rim.
            int bursts=duration*52;
            for (int i=0;i<bursts+1480;i++) {
                int x=rng.Next(size.Width),y=rng.Next(size.Height);
                int j=4*(y*size.Width+x);
                double at=(256*field[j]+field[j+1])/65535.0;
                bool spark=i<bursts;
                double delay=spark?.028*rng.NextDouble():.022+.055*rng.NextDouble();
                int count=spark?3+(int)(11*Math.Pow(rng.NextDouble(),2.4)):0;
                events.Add(new Origin { tick=(int)Math.Ceiling((at+delay)*duration*Hz),
                    x=(x+.5f)/scale,y=(y+.5f)/scale,count=count });
            }
            events.Sort((a,b)=>a.tick.CompareTo(b.tick));
            Events=events.ToArray();
        }

        // Strength is bounded by [0.085, 0.185]. Integrate from zero so
        // moving texture coordinates have the same drift at every frame rate.
        public void Wind(double t,out float wind,out float travel) {
            double a=t*.31+phase,b=t*.57+phase*2;
            wind=Direction*(float)(.135+.033*Math.Sin(a)+.017*Math.Sin(b));
            travel=Direction*(float)(.135*t+.033/.31*(Math.Cos(phase)-Math.Cos(a))
                +.017/.57*(Math.Cos(2*phase)-Math.Cos(b)));
        }

        // Run outside benchmark timing. Include the last possible landings
        // and check the integral used to advect flames and smoke as well.
        public string WindStatistics() {
            int ticks=(Duration+30)*Hz, reversals=0;
            float min=float.MaxValue,max=float.MinValue,previous=0;
            for (int i=0;i<=ticks;i++) {
                float wind,travel;
                Wind(i/(double)Hz,out wind,out travel);
                min=Math.Min(min,wind); max=Math.Max(max,wind);
                if (!(wind*Direction>0) || (i>0 && !((travel-previous)*Direction>0))) reversals++;
                previous=travel;
            }
            return string.Format(System.Globalization.CultureInfo.InvariantCulture,
                "Wind samples={0} min={1:F5} max={2:F5} reversals={3}",ticks+1,min,max,reversals);
        }
    }

    internal sealed class Simulation
    {
        const float Dt=1f/Burn.Hz;
        public const int Bins=512,Capacity=4096,Layers=80;
        public readonly Burn Plan;
        // RGBA32F texels. Each sprite uses two texels (position, major axis,
        // aspect, heat, noise seed, material). Pile samples include impact time.
        public readonly float[] Sprites=new float[Capacity*8], Pile=new float[Bins*4*(Layers+1)];
        readonly float[] landedAt=new float[Capacity],coolRate=new float[Capacity];
        public float MeanHeat,MeanAsh;
        public int Tick,Settled,Flakes,Sparks;
        public float Gust,Travel;
        public delegate void Impact(float pan,int sparks,float size);
        struct Body {
            public float x,y,vx,vy,size,spin,phase,life,age,id;
            public bool spark;
        }
        readonly Body[] bodies=new Body[Capacity];
        Random rng;
        int cursor,live;
        float Rand() { return (float)rng.NextDouble(); }
        public Simulation(Burn burn) { Plan=burn; Reset(); }
        void Reset() {
            Tick=cursor=live=Settled=0;
            rng=new Random(Plan.Seed^0x3ef0);
            Array.Clear(Pile,0,Pile.Length);
        }
        void Spawn(Burn.Origin o,Impact hit) {
            bool spark=o.count>0;
            if (spark && hit!=null) hit(o.x/Plan.Width,o.count,0);
            for (int n=0;n<Math.Max(1,o.count) && live+Settled<Capacity;n++) {
                Body p=new Body();
                p.x=o.x; p.y=o.y; p.spark=spark; p.id=Rand();
                p.size=spark?.7f+Rand()*1.8f:6+14*Rand();
                p.phase=Rand()*6.28f; p.spin=(Rand()-.5f)*5;
                p.vx=(Rand()-.5f)*(spark?320:76);
                p.vy=spark?-206-Rand()*315:-12-Rand()*52;
                p.life=spark?.86f+Rand()*1.95f:3.4f+Rand()*2;
                bodies[live++]=p;
            }
        }

        void Sprite(int i,float x,float y,float ax,float ay,float aspect,float heat,float id,float kind) {
            int p=i*8;
            Sprites[p]=x; Sprites[p+1]=y; Sprites[p+2]=ax; Sprites[p+3]=ay;
            Sprites[p+4]=aspect; Sprites[p+5]=heat; Sprites[p+6]=id; Sprites[p+7]=kind;
        }
        void Land(ref Body p,int bin,Impact hit) {
            float surface=Plan.Height-Pile[bin*4];
            float tilt=.95f*(Rand()-.5f);
            float time=Tick*Dt,rate=1/(12+.60f*p.size);
            landedAt[Settled]=time;
            coolRate[Settled]=rate;
            Sprite(Settled++,p.x,surface-.18f*p.size,p.size,tilt*p.size,.32f+Rand()*.39f,1,p.id,2);
            if (hit!=null) hit(p.x/Plan.Width,0,p.size);
            // Compact the volume across the contact patch. Limit the slope
            // by moving loose grains to the lower of two neighbouring bins.
            float dx=Plan.Width/Bins;
            int r=Math.Max(2,(int)(1.6f*p.size/dx));
            for (int i=Math.Max(0,bin-r);i<=Math.Min(Bins-1,bin+r);i++) {
                float w=1-Math.Abs(i-bin)/(float)r;
                Pile[i*4]+=w*.74f*p.size*p.size/(dx*r);
            }
            for (int k=0;k<3;k++)
                for (int i=Math.Max(0,bin-r-4);i<Math.Min(Bins-1,bin+r+4);i++) {
                    int b=i*4;
                    float d=Pile[b]-Pile[b+4];
                    float move=.5f*(d-Math.Max(-dx,Math.Min(dx,d)));
                    Pile[b]-=move; Pile[b+4]+=move;
                }
            // Row zero holds the surface profile. Stamp only the newly
            // occupied depth slices, preserving cool layers below fresh fuel.
            for (int i=Math.Max(0,bin-r-4);i<=Math.Min(Bins-1,bin+r+4);i++) {
                int b=i*4;
                float previous=Pile[b+3];
                if (Pile[b]>previous+.01f) {
                    Pile[b+1]=time; Pile[b+2]=rate;
                    for (int z=(int)(previous/4);z<Layers && z*4<Pile[b];z++) {
                        int k=b+(z+1)*4*Bins;
                        Pile[k]=time; Pile[k+1]=rate;
                    }
                }
                Pile[b+3]=Pile[b];
            }
        }
        float Heat(int i,float time) {
            return Math.Max(0,1-Math.Max(0,time-landedAt[i])*coolRate[i]);
        }
        // Only the last 24 seconds can still contribute heat to the mixer.
        public float Smoulder(double seconds) {
            float sum=0,t=(float)seconds;
            for (int i=Settled-1;i>=0 && t-landedAt[i]<24;i--)
                sum+=Heat(i,t);
            return Math.Min(1,sum/230);
        }
        static readonly float[] sine=MakeSine();
        static float[] MakeSine() {
            float[] values=new float[2048];
            for(int i=0;i<values.Length;i++) values[i]=(float)Math.Sin(i*Math.PI/1024);
            return values;
        }
        static float Sin(float f) { return sine[(int)(f*325.94932f)&2047]; }
        bool Move(ref Body p,float t,float wind,Impact hit) {
            p.age+=Dt;
            float air=wind*(1+.12f*Sin(p.y*.012f+p.x*.004f+t*.67f));
            if (p.spark) {
                if (p.age>=p.life || p.y<0) return false;
                // Curl of a time-varying stream function (three oblique
                // waves). Each velocity is perpendicular to its wave vector.
                float a=Sin(p.x*.022f+p.y*.031f+t*3.1f);
                float b=Sin(p.x*.044f-p.y*.021f-t*4.7f);
                float c=Sin(p.x*.066f+p.y*.083f+t*6.4f);
                p.vx+=Dt*5*(air*172+65*a-27*b+41*c-p.vx);
                p.vy+=Dt*3*(-181-86*a-74*b-49*c-p.vy);
            } else {
                float wobble=Sin(p.phase+t*(3.8f+p.id*2.2f));
                float drag=2.55f+.93f*wobble-1.1f*p.id;
                p.vx+=Dt*2.9f*(air*92+wobble*71-p.vx);
                p.vy+=Dt*(343-drag*p.vy);
            }
            p.x+=Dt*p.vx; p.y+=Dt*p.vy;
            if (p.x<0 || p.x>=Plan.Width) return false;
            int bin=(int)(p.x/Plan.Width*Bins);
            if (!p.spark && p.y+p.size*.34f>=Plan.Height-Pile[bin*4]) {
                Land(ref p,bin,hit);
                return false;
            }
            return true;
        }
        public void Advance(double seconds,Impact hit=null) {
            int target=(int)(Math.Min(seconds,Plan.Duration+30)*Burn.Hz+1e-7);
            if (Tick>target) Reset();
            while (Tick<target) {
                if (live==0 && cursor==Plan.Events.Length) { Tick=target; break; }
                float t=++Tick*Dt;
                Plan.Wind(t,out Gust,out Travel);
                for (int i=live-1;i>=0;i--)
                    if (!Move(ref bodies[i],t,Gust,hit)) bodies[i]=bodies[--live];
                while (cursor<Plan.Events.Length && Plan.Events[cursor].tick<=Tick)
                    Spawn(Plan.Events[cursor++],hit);
            }
            Plan.Wind(seconds,out Gust,out Travel);
        }
        public int DrawList(double seconds) {
            Advance(seconds);
            float dt=(float)(seconds-Tick/(double)Burn.Hz);
            Flakes=Sparks=0;
            MeanHeat=MeanAsh=0;
            for (int i=0;i<Settled;i++) {
                float heat=Heat(i,(float)seconds);
                float ash=Math.Min(1,Math.Max(0,(.46f-heat)*2.5f));
                Sprites[8*i+5]=heat;
                Sprites[8*i+7]=2+ash;
                MeanHeat+=heat; MeanAsh+=ash;
            }
            if (Settled>0) { MeanHeat/=Settled; MeanAsh/=Settled; }
            for (int i=0;i<live;i++) {
                Body p=bodies[i];
                float x=p.x+p.vx*dt,y=p.y+p.vy*dt;
                float age=p.age+dt,heat=Math.Max(0,1-age/p.life);
                if (p.spark) {
                    float len=(float)Math.Sqrt(p.vx*p.vx+p.vy*p.vy)+.01f;
                    float extent=4*p.size+.024f*len;
                    Sprite(Settled+i,x,y,p.vx/len*extent,p.vy/len*extent,3.8f*p.size/extent,heat,p.id,0);
                    Sparks++;
                } else {
                    float angle=p.phase+p.spin*age+.87f*Sin(4*age+p.phase);
                    float fold=.14f+.64f*Math.Abs(Sin(p.phase+age*5));
                    Sprite(Settled+i,x,y,Sin(angle+1.5708f)*p.size,Sin(angle)*p.size,fold,.85f+.15f*heat,p.id,1);
                    Flakes++;
                }
            }
            return Settled+live;
        }
    }
}
