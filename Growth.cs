using System;
using System.Drawing;
using System.Collections.Generic;
using System.Threading.Tasks;

namespace FieryDesktop
{
    internal sealed partial class Growth
    {
        const int Step=4;
        readonly int w,h,nx,ny;
        readonly float scale;
        readonly Random random;
        readonly float[] grain=new float[256*256];
        public readonly float[] Activity=new float[1001],Balance=new float[1001];
        public readonly byte[] Turbulence=new byte[512*512*4];

        int Cell(int x,int y) { return (y/Step)*nx+x/Step; }
        static float Mix(float a,float b,float t) { return a+(b-a)*t; }
        static float Clamp(float t) { return Math.Max(0,Math.Min(1,t)); }
        static byte Pack(float t) { return (byte)(255*Clamp(t)+.5f); }

        public Growth(Size size,int seed) {
            w=size.Width; h=size.Height;
            nx=(w+Step-1)/Step; ny=(h+Step-1)/Step;
            scale=Math.Max(.36f,Math.Min(1.85f,(float)Math.Sqrt(w*(double)h/2073600)));
            random=new Random(seed);
            clutter=new int[nx*ny];
            var noise=new Random(seed^0x51ae);
            for (int i=0;i<grain.Length;i++) grain[i]=(float)noise.NextDouble()-.5f;
        }

        float Noise(float x,float y,int mask=255,int offset=0) {
            int a=(int)Math.Floor(x),b=(int)Math.Floor(y);
            float u=x-a,v=y-b;
            u=u*u*(3-2*u); v=v*v*(3-2*v);
            int l=a&mask,r=(a+1)&mask,t=((b&mask)<<8)^offset,s=(((b+1)&mask)<<8)^offset;
            return Mix(Mix(grain[t+l],grain[t+r],u),Mix(grain[s+l],grain[s+r],u),v);
        }

        // Pre-filtered independent octaves for the advected flow field.
        void MakeTile() {
            Parallel.For(0,512,y=>{
                for (int x=0;x<512;x++) {
                    for (int c=0;c<4;c++) {
                        float v=0,amp=.72f;
                        for (int n=c==2?4:c==3?32:8;n<=256;n*=2) {
                            v+=amp*Noise(x*n/512f,y*n/512f,n-1,15872*c);
                            amp*=c==2?.42f:.56f;
                        }
                        Turbulence[4*(y*512+x)+c]=Pack(.5f+v);
                    }
                }
            });
        }

        // Four separated starts. Prefer ends of the taskbar, then junctions on
        // large panels. On a blank page use the perimeter as kindling.
        int[] Starts() {
            int[] start=new int[4];
            for (int k=0;k<start.Length;k++) {
                double best=-1;
                int winner=Cell(k%2==0?w-1:0,k<2?h-1:0);
                foreach (Edge e in edges) {
                    if (e.kind==Shape.Detail) continue;
                    int x=e.p%w,y=e.p/w;
                    double near=1;
                    for (int j=0;j<k;j++) {
                        double a=(x-(start[j]%nx)*Step)/(double)w,b=(y-(start[j]/nx)*Step)/(double)h;
                        near=Math.Min(near,(a*a+b*b)*5);
                    }
                    double score=near*(.3+random.NextDouble())*e.size*e.size;
                    score*=e.kind==Shape.Corner?9:e.kind==Shape.Bend?4:1;
                    if (k==0 && y>.86*h) score*=16;
                    if (k==1 && y<.5*h) score*=5;
                    if (score>best) { best=score; winner=Cell(x,y); }
                }
                start[k]=winner;
            }
            return start;
        }

        // Integer travel times permit a circular bucket queue. The longest
        // individual step costs less than 256 ticks, including diagonal steps.
        float[] Spread() {
            int count=nx*ny;
            var cost=new int[count];
            var time=new int[count];
            for (int i=0;i<count;i++) {
                float x=(i%nx)*Step/scale,y=(i/nx)*Step/scale;
                cost[i]=(int)(38+38*Noise(x/87,y/87)+24*Noise(x/29,y/29)+17*Noise(x/9,y/9));
                cost[i]=Math.Max(10,cost[i]);
                time[i]=int.MaxValue;
            }
            foreach (Edge e in edges) {
                int k=Cell(e.p%w,e.p/w);
                int speed=e.kind==Shape.Detail?26:e.size==4?5:e.size==3?8:13;
                cost[k]=Math.Min(cost[k],speed);
            }
            var queue=new Queue<int>[256];
            for (int i=0;i<256;i++) queue[i]=new Queue<int>();
            int[] starts=Starts();
            int pending=0,now=0;
            for (int k=0;k<starts.Length;k++) {
                int p=starts[k],t=k*57;
                if (t>=time[p]) continue;
                time[p]=t; queue[t].Enqueue(p); pending++;
            }
            var order=new List<int>(count);
            while (pending>0) {
                Queue<int> q=queue[now&255];
                if (q.Count==0) { now++; continue; }
                int i=q.Dequeue(); pending--;
                if (time[i]!=now) continue;
                order.Add(i);
                int x=i%nx,y=i/nx;
                for (int dy=-1;dy<=1;dy++)
                for (int dx=-1;dx<=1;dx++) {
                    if ((uint)(x+dx)>=nx || (uint)(y+dy)>=ny || (dy==0 && dx==0)) continue;
                    int j=i+dy*nx+dx;
                    int step=(cost[i]+cost[j])*(dx*dy==0?100:141)/200;
                    int t=now+(dy<0?step*4/5:step);
                    if (t>=time[j]) continue;
                    time[j]=t; queue[t&255].Enqueue(j); pending++;
                }
            }

            // Blend distance with area rank to keep a few remote corners
            // from consuming half the burn. Preserve equal arrival times.
            float span=Math.Max(1,time[order[(int)(.97*count)]]);
            float[] arrival=new float[count];
            int rank=0;
            for (int k=0;k<count;k++) {
                int i=order[k];
                if (time[i]!=time[order[rank]]) rank=k;
                float d=time[i]/span;
                d=d<1?.88f*d:1-.12f/(1+5*(d-1));
                arrival[i]=.006f+.914f*(.64f*d+.36f*rank/count);
                int bin=(int)(arrival[i]*1000);
                Activity[bin]++;
                Balance[bin]+=(i%nx+.5f)/nx;
            }
            // Approximate the fraction actively flaming in each 1/1000 cycle.
            float total=0,moment=0;
            for (int i=Activity.Length-1;i>=0;i--) {
                total+=Activity[i];
                Activity[i]=total;
                moment+=Balance[i]; Balance[i]=moment;
            }
            for (int i=Activity.Length-1;i>=0;i--) {
                int j=Math.Max(0,i-55);
                float active=Activity[j]-Activity[i];
                Balance[i]=active>0?(Balance[j]-Balance[i])/active:.5f;
                Activity[i]=Clamp(active/(count*.085f));
            }
            return arrival;
        }

        // Difference between the two closest irregular cell distances gives
        // thin fissures through thicker plates of charcoal.
        float Crack(float u,float v) {
            float first=10,second=10;
            int x=(int)u,y=(int)v;
            for (int b=y-1;b<=y+1;b++)
            for (int a=x-1;a<=x+1;a++) {
                int i=(a&255)+((b&255)<<8);
                float dx=a+.5f+.92f*grain[i]-u,dy=b+.5f+.92f*grain[i^31373]-v;
                float d=dx*dx+dy*dy;
                if (d<first) { second=first; first=d; }
                else if (d<second) second=d;
            }
            return Clamp(1-(second-first)*9);
        }

        public byte[] Build(Bitmap source) {
            Detect(source);
            float[] arrival=Spread();
            byte[] map=new byte[w*h*4];
            MakeTile();
            Parallel.For(0,h,y=>{
                float b=y/scale;
                for (int x=0;x<w;x++) {
                    float a=x/scale;
                    int i=Cell(x,y),j=y/Step+1<ny?i+nx:i,r=x/Step+1<nx?1:0;
                    float f=(x%Step)/(float)Step;
                    float t=Mix(Mix(arrival[i],arrival[i+r],f),Mix(arrival[j],arrival[j+r],f),(y%Step)/(float)Step);
                    float wide=Noise(a/61,b/61),fine=Noise(a/5,b/5),mid=Noise(a/16,b/16);
                    float grit=grain[(x&255)+((y&255)<<8)];
                    float crack=Crack(1024+(a+mid*14+fine*3)/26,1024+(b+wide*29+fine*5)/19);
                    float ash=.36f+wide*.4f+mid*.29f+fine*.4f+grit*.43f-crack*.17f;
                    float coal=crack*(.62f+mid*.6f+wide*.4f)+.15f+fine*.5f+grit*.4f;
                    int p=(y*w+x)*4;
                    int value=(int)(t*65535+.5f);
                    map[p]=(byte)(value>>8); map[p+1]=(byte)value;
                    map[p+2]=Pack(ash); map[p+3]=Pack(coal);
                }
            });
            return map;
        }
    }
}