using System;
using System.IO;
using System.Runtime.InteropServices;
using System.Threading;

namespace FieryDesktop
{
    // One continuous sample clock for both waveOut and offline PCM. No loop seam,
    // external recordings or OS mixer changes. Synthesis and audio: CC0-1.0.
    internal sealed class FireSynth
    {
        public const int Hz=48000;
        readonly Simulation sim;
        readonly Simulation.Impact impact;
        readonly double step;
        long clock;
        uint state;
        double Random() {
            state^=state<<13; state^=state>>17; state^=state<<5;
            return state*(1.0/4294967296.0);
        }

        // Damped resonators for sharp gas pops, little secondary cracks,
        // and lower, papery taps. Landings add a longer filtered noise tail.
        sealed class Voice {
            public double gain,decay,pan,freq,last,prev,noise,rustle;
            public double Tick(double white) {
                double next=freq*last-.944*prev+.13*white;
                prev=last; last=next;
                noise+=.56*(white-noise);
                double result=gain*(.46*next+noise)+rustle*(white-noise);
                gain*=decay; rustle*=.99929;
                return result;
            }
        }
        readonly Voice[] voices=new Voice[24];
        double slow,low,body,mid,high,l,r,air,cluster,level,pan=.5,wind,slowWind,rush,windLevel;
        double target,position,draft,start,embers;
        public FireSynth(Burn burn,double rate) {
            sim=new Simulation(burn); impact=OnImpact; step=rate/Hz;
            state=(uint)burn.Seed^0x595e4af1u;
            if (state==0) state=1;
            for (int i=0;i<voices.Length;i++) voices[i]=new Voice();
        }
        void Strike(double x,double gain,double pitch,double decay,double rustle) {
            Voice p=voices[0];
            foreach (Voice v in voices) if (v.gain+v.rustle<p.gain+p.rustle) p=v;
            p.pan=.045+.91*x;
            p.gain=gain; p.rustle=rustle;
            p.decay=decay;
            p.freq=1.943*Math.Cos(pitch*2*Math.PI/Hz);
            p.last=p.prev=p.noise=0;
        }
        void OnImpact(float x,int sparks,float size) {
            if (sparks==0) {
                Strike(x,.0028*size,920+Random()*1900,.991,.0019*size);
            } else {
                double weight=sparks/13.0;
                cluster=Math.Min(2,cluster+weight);
                Strike(x,(.023+.30*weight*weight)*(.48+.52*Random()),
                    650+Random()*4200,.989+.0098*weight,0);
            }
        }
        void Control(double time) {
            sim.Advance(time,impact);
            Growth map=sim.Plan.Map;
            double index=Math.Min(1000,time*1000/sim.Plan.Duration);
            int k=(int)index;
            target=k==1000?0:map.Activity[k]+(index-k)*(map.Activity[k+1]-map.Activity[k]);
            position=map.Balance[k];
            draft=Math.Abs(sim.Gust);
            start=Math.Min(1,index/45);
            embers=sim.Smoulder(time);
        }
        static short Pcm(double x) {
            return (short)(32760*x/(1+Math.Abs(x)));
        }
        public void Fill(short[] data,int frames) {
            for (int n=0;n<frames;n++,clock++) {
                // 5 ms controls tied to the sample clock, independent of buffer size.
                if (clock%240==0) Control(clock*step);
                level+=(target-level)*.00023;
                pan+=(position-pan)*.00018;
                windLevel+=(draft-windLevel)*.00032;
                double w=2*Random()-1;
                low+=.021*(w-low); slow+=.005*(low-slow);
                body+=.033*(low-body); mid+=.095*(w-mid); high+=.36*(w-high);
                l+=.14*(2*Random()-1-l); r+=.14*(2*Random()-1-r);
                air+=.00042*(2*Random()-1-air);
                double flutter=Math.Max(.34,1+air*20);
                double bed=level*(.68+.34*windLevel)*flutter;
                double roar=(body-slow)*1.22+(mid-low)*.137+(high-mid)*.039;
                double stereo=(pan-.5)*1.52;
                wind+=(.036+.041*windLevel)*(Random()*2-1-wind);
                slowWind+=.012*(wind-slowWind); rush+=.11*(wind-rush);
                double gust=(rush-slowWind)*windLevel*(.016*start*embers+.34*level);
                double bias=.18*sim.Plan.Direction;
                double hiss=.021*embers+.022*level;
                double left=bed*(roar*(1-stereo)+l*.085)+gust*(1-bias)+hiss*(l+.26*(high-mid));
                double right=bed*(roar*(1+stereo)+r*.085)+gust*(1+bias)+hiss*(r+.26*(high-mid));
                cluster*=.99948;
                if (Random()*Hz<2.6*embers+35*level*flutter+117*cluster) {
                    double x=level<.04?Random():pan*.52+.48*Random();
                    Strike(x,(.013+.082*level+.046*cluster)*Random(),1200+Random()*4900,.983+.013*Random(),0);
                }
                foreach (Voice v in voices) {
                    if (v.gain+v.rustle<.00004) continue;
                    double hit=v.Tick(Random()*2-1);
                    left+=hit*(1-v.pan); right+=hit*v.pan;
                }
                data[n*2]=Pcm(left);
                data[n*2+1]=Pcm(right);
            }
        }
    }

    internal sealed unsafe class Sound : IDisposable
    {
        [StructLayout(LayoutKind.Sequential,Pack=2)]
        struct Format {
            public ushort tag,channels;
            public uint rate,bytesPerSecond;
            public ushort blockAlign,bits,extra;
        }
        [StructLayout(LayoutKind.Sequential)]
        struct Header {
            public IntPtr data;
            public uint length,recorded;
            public IntPtr user;
            public volatile uint flags;
            public uint loops;
            public IntPtr next,reserved;
        }
        [DllImport("winmm.dll")] static extern int waveOutOpen(out IntPtr handle,uint device,ref Format fmt,IntPtr callback,IntPtr user,uint flags);
        [DllImport("winmm.dll")] static extern int waveOutPrepareHeader(IntPtr handle,Header* header,int size);
        [DllImport("winmm.dll")] static extern int waveOutWrite(IntPtr handle,Header* header,int size);
        [DllImport("winmm.dll")] static extern int waveOutReset(IntPtr handle);
        [DllImport("winmm.dll")] static extern int waveOutUnprepareHeader(IntPtr handle,Header* header,int size);
        [DllImport("winmm.dll")] static extern int waveOutClose(IntPtr handle);

        const int Frames=1920, Buffers=4;
        readonly FireSynth synth;
        readonly Thread thread;
        readonly ManualResetEvent stop=new ManualResetEvent(false);
        Sound(FireSynth source) {
            synth=source;
            thread=new Thread(Pump) { IsBackground=true, Name="Fire audio" };
        }
        public static Sound Start(Burn burn,double rate) {
            var player=new Sound(new FireSynth(burn,rate));
            player.thread.Start();
            return player;
        }
        void Pump() {
            var fmt=new Format { tag=1,channels=2,rate=FireSynth.Hz,bytesPerSecond=4*FireSynth.Hz,blockAlign=4,bits=16 };
            IntPtr device;
            short[] scratch=new short[Frames*2];
            Header* queue=stackalloc Header[Buffers];
            // No audio endpoint is normal on remote and locked sessions.
            if (waveOutOpen(out device,uint.MaxValue,ref fmt,IntPtr.Zero,IntPtr.Zero,0)!=0) return;
            int prepared=0;
            IntPtr samples=IntPtr.Zero;
            try {
                samples=Marshal.AllocHGlobal(Frames*Buffers*4);
                for (;prepared<Buffers;prepared++) {
                    queue[prepared]=new Header { data=samples+prepared*Frames*4,length=Frames*4 };
                    if (waveOutPrepareHeader(device,queue+prepared,sizeof(Header))!=0) return;
                }
                int current=0;
                while (!stop.WaitOne(0)) {
                    Header* h=queue+current;
                    if ((h->flags&16)!=0) { stop.WaitOne(6); continue; } // WHDR_INQUEUE
                    synth.Fill(scratch,Frames);
                    Marshal.Copy(scratch,0,h->data,scratch.Length);
                    if (waveOutWrite(device,h,sizeof(Header))!=0) return;
                    current=(current+1)%Buffers;
                }
            } finally {
                waveOutReset(device);
                for (int i=0;i<prepared;i++) waveOutUnprepareHeader(device,queue+i,sizeof(Header));
                waveOutClose(device);
                Marshal.FreeHGlobal(samples);
            }
        }
        public void Dispose() {
            stop.Set();
            thread.Join();
            stop.Dispose();
        }

        public static void Export(string path,double seconds,Burn burn,double rate) {
            var synth=new FireSynth(burn,rate);
            int remaining=(int)Math.Round(seconds*FireSynth.Hz);
            short[] samples=new short[Frames*2];
            byte[] bytes=new byte[Frames*4];
            using (var writer=new BinaryWriter(File.Create(path))) {
                writer.Write(0x46464952); writer.Write(36+remaining*4); writer.Write(0x45564157);
                writer.Write(0x20746d66); writer.Write(16); writer.Write((short)1); writer.Write((short)2);
                writer.Write(FireSynth.Hz); writer.Write(FireSynth.Hz*4);
                writer.Write((short)4); writer.Write((short)16);
                writer.Write(0x61746164); writer.Write(remaining*4);
                while (remaining>0) {
                    int n=Math.Min(remaining,Frames);
                    synth.Fill(samples,n);
                    Buffer.BlockCopy(samples,0,bytes,0,n*4);
                    writer.Write(bytes,0,n*4);
                    remaining-=n;
                }
            }
        }
    }
}
