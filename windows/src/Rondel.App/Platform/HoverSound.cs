using NAudio.Wave;
using NAudio.Wave.SampleProviders;
using Rondel.Core;

namespace Rondel.App.Platform;

/// Short synthesized ticks as the pointer crosses ring slices (port of HoverSound.swift).
/// Same five styles and three volumes; low-latency output through NAudio.
internal sealed class HoverSound : IDisposable
{
    public static HoverSound Shared { get; } = new();
    public static readonly string[] Styles = { "tick", "soft", "glass", "wood", "bubble" };
    public static readonly string[] Volumes = { "quiet", "medium", "loud" };

    const int Rate = 48000;
    readonly WaveFormat format = WaveFormat.CreateIeeeFloatWaveFormat(Rate, 1);
    readonly MixingSampleProvider mixer;
    WasapiOutOrWaveOut? output;
    readonly Dictionary<string, float[]> cache = new();

    HoverSound()
    {
        mixer = new MixingSampleProvider(format) { ReadFully = true };
    }

    void EnsureStarted()
    {
        if (output != null) return;
        output = new WasapiOutOrWaveOut(mixer);
    }

    public void Play(bool enabledSlice)
    {
        var p = Prefs.Current;
        if (!p.HoverSoundsEnabled) return;
        Play(p.HoverSoundStyle, p.HoverSoundVolume, enabledSlice);
    }

    public void Preview() { var p = Prefs.Current; Play(p.HoverSoundStyle, p.HoverSoundVolume, true); }

    void Play(string style, string volume, bool enabledSlice)
    {
        try
        {
            EnsureStarted();
            var key = $"{style}-{volume}-{enabledSlice}";
            if (!cache.TryGetValue(key, out var samples)) cache[key] = samples = Render(style, volume, !enabledSlice);
            mixer.AddMixerInput(new RawSourceSampleProvider(samples, format));
        }
        catch (Exception e) { Log.Write($"sound: {e.Message}"); }
    }

    static float Gain(string volume) => volume switch { "quiet" => 0.35f, "loud" => 1.2f, _ => 0.7f };

    static float[] Render(string style, string volume, bool muted)
    {
        var pitch = muted ? 0.55 : 1.0;
        var g = Gain(volume) * (muted ? 0.45f : 1f);
        return style switch
        {
            "tick" => Tone(new[] { (2600 * pitch, 1.0), (5230 * pitch, 0.35) }, 0.022, 0.0045, g * 0.22f),
            "soft" => Tone(new[] { (1250 * pitch, 1.0), (2500 * pitch, 0.12) }, 0.045, 0.011, g * 0.17f, attack: 0.004),
            "glass" => Tone(new[] { (3150 * pitch, 1.0), (4725 * pitch, 0.45), (6930 * pitch, 0.25) }, 0.09, 0.024, g * 0.11f),
            "bubble" => Tone(new[] { (700 * pitch, 1.0) }, 0.05, 0.014, g * 0.22f, sweep: 1.9),
            _ => Tone(new[] { (520 * pitch, 1.0), (1380 * pitch, 0.4) }, 0.04, 0.008, g * 0.30f, noise: 0.25), // wood
        };
    }

    /// Sine partials with a short attack and exponential decay; `sweep` bends pitch up, `noise` adds a woody click.
    static float[] Tone((double Freq, double Amp)[] partials, double duration, double decay, float gain,
                        double attack = 0.0012, double sweep = 1, double noise = 0)
    {
        var n = (int)(Rate * duration);
        var data = new float[n];
        var phases = new double[partials.Length];
        var rng = new Random(42); var lowpassed = 0.0;
        for (var i = 0; i < n; i++)
        {
            var t = (double)i / Rate; var bend = 1 + (sweep - 1) * (t / duration);
            var sample = 0.0;
            for (var k = 0; k < partials.Length; k++) { phases[k] += 2 * Math.PI * partials[k].Freq * bend / Rate; sample += Math.Sin(phases[k]) * partials[k].Amp; }
            if (noise > 0) { lowpassed += (rng.NextDouble() * 2 - 1 - lowpassed) * 0.35; sample += lowpassed * noise * Math.Exp(-t / 0.003); }
            var env = Math.Min(1, t / attack) * Math.Exp(-t / decay) * Math.Min(1, (duration - t) / 0.003);
            data[i] = (float)(sample * env) * gain;
        }
        return data;
    }

    public void Dispose() => output?.Dispose();

    /// Plays a fixed float buffer once.
    sealed class RawSourceSampleProvider(float[] data, WaveFormat format) : ISampleProvider
    {
        int position;
        public WaveFormat WaveFormat => format;
        public int Read(Span<float> buffer)
        {
            var n = Math.Min(buffer.Length, data.Length - position);
            data.AsSpan(position, n).CopyTo(buffer);
            position += n;
            return n;
        }
    }

    /// Low-latency WASAPI output, falling back to WaveOut.
    sealed class WasapiOutOrWaveOut : IDisposable
    {
        readonly IWavePlayer player;
        public WasapiOutOrWaveOut(ISampleProvider source)
        {
            try { player = new WasapiOut(NAudio.CoreAudioApi.AudioClientShareMode.Shared, 20); player.Init(source); }
            catch { player = new WaveOutEvent(); player.Init(source); }
            player.Play();
        }
        public void Dispose() => player.Dispose();
    }
}
