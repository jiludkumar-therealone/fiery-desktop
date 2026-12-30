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
        readonly float[] activity;
        readonly double step;
        long clock;
        uint state;
        double Random() {
            state^=state<<13; state^=state>>17; state^=state<<5;
            return state*(1.0/4294967296.0);
        }

        // Each pocket of trapped gas releases a noisy transient and a short
        // damped resonance. Low, woody snaps ring longer than the fine ticks.
        sealed class Pop
        {
            public double gain,decay,pan,freq,last,prev,noise;
            public double Tick(double white) {
                double next=freq*last-.952*prev+.16*white;
                prev=last; last=next;
                noise+=.63*(white-noise);
                double result=gain*(.50*next+noise);
                gain*=decay;
                return result;
            }
        }
        readonly Pop[] pops=new Pop[12];
        double slow,low,body,mid,high,l,r,air,cluster,level;
        public FireSynth(int seed,float[] heat,int duration,double rate) {
            activity=heat; step=1000*rate/(duration*Hz);
            state=(uint)seed^0x595e4af1u;
            if (state==0) state=1;
            for (int i=0;i<pops.Length;i++) pops[i]=new Pop();
        }
        void Ignite(double strength) {
            Pop p=pops[0];
            foreach (Pop v in pops) if (v.gain<p.gain) p=v;
            double weight=Random(), pitch=Random();
            p.pan=.09+.82*Random();
            p.gain=(.012+.19*weight*weight*weight)*strength+.026*(1-strength);
            p.decay=.986+.0128*weight;
            p.freq=1.951*Math.Cos((570+pitch*pitch*5100)*2*Math.PI/Hz);
            p.last=p.prev=p.noise=0;
            if (weight>.71) cluster=Math.Min(1.45,cluster+.6*Random());
        }
        static short Pcm(double x) {
            return (short)(32760*x/(1+Math.Abs(x)));
        }
        public void Fill(short[] data,int frames) {
            for (int n=0;n<frames;n++,clock++) {
                double index=Math.Min(1000,clock*step);
                int k=(int)index;
                double heat=k==1000?0:activity[k]+(index-k)*(activity[k+1]-activity[k]);
                double start=Math.Min(1,index/30);
                level+=(Math.Sqrt(heat)-level)*.00015;
                // Filter banks share a low centre but uncorrelated stereo air.
                double w=2*Random()-1;
                low+=.021*(w-low); slow+=.005*(low-slow);
                body+=.033*(low-body); mid+=.095*(w-mid); high+=.36*(w-high);
                l+=.14*(2*Random()-1-l); r+=.14*(2*Random()-1-r);
                air+=.00042*(2*Random()-1-air);
                double gust=Math.Max(.42,1+air*26);
                double bed=(.003*start+level*.62)*gust;
                double roar=(body-slow)*1.12+(mid-low)*.125+(high-mid)*.032;
                double left=bed*(roar+l*.081),right=bed*(roar+r*.081);

                cluster*=.99954;
                if (Random()*Hz<start*(2.1+42*level*gust+93*cluster))
                    Ignite(start*(.23+.77*level));
                foreach (Pop pop in pops) {
                    if (pop.gain<.00004) continue;
                    double hit=pop.Tick(Random()*2-1);
                    left+=hit*(1-pop.pan); right+=hit*pop.pan;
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
        public static Sound Start(int seed,float[] heat,int duration,double rate) {
            var player=new Sound(new FireSynth(seed,heat,duration,rate));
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

        public static void Export(string path,double seconds,int seed,float[] heat,int duration,double rate) {
            var synth=new FireSynth(seed,heat,duration,rate);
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