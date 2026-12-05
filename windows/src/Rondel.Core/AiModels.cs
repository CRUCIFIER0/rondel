using ImageMagick;
using Microsoft.ML.OnnxRuntime;
using Microsoft.ML.OnnxRuntime.Tensors;
using Whisper.net;

namespace Rondel.Core;

// On-device models standing in for Apple's Vision and Speech frameworks. All run locally and offline.
// They're optional: if a model file is missing, the matching slice is greyed out.

/// U²-Net (u2netp.onnx, ~5 MB, Apache-2.0): salient-object mask → transparent PNG.
public sealed class OnnxBackgroundRemover(string modelPath) : IBackgroundRemover
{
    readonly Lazy<InferenceSession> session = new(() => new InferenceSession(modelPath));

    public void RemoveBackground(string input, string outputPng)
    {
        using var original = new MagickImage(input);
        original.AutoOrient();
        const int S = 320;
        using var small = (MagickImage)original.Clone();
        small.Resize(new MagickGeometry(S, S) { IgnoreAspectRatio = true });
        small.ColorSpace = ColorSpace.sRGB;
        using var px = small.GetPixels();
        var rgb = px.ToByteArray(PixelMapping.RGB)!;
        var tensor = new DenseTensor<float>(new[] { 1, 3, S, S });
        float[] mean = { 0.485f, 0.456f, 0.406f }, std = { 0.229f, 0.224f, 0.225f };
        for (var y = 0; y < S; y++)
        for (var x = 0; x < S; x++)
        for (var c = 0; c < 3; c++)
            tensor[0, c, y, x] = (rgb[(y * S + x) * 3 + c] / 255f - mean[c]) / std[c];

        var name = session.Value.InputMetadata.Keys.First();
        using var results = session.Value.Run(new[] { NamedOnnxValue.CreateFromTensor(name, tensor) });
        var mask = results.First().AsTensor<float>();
        float min = float.MaxValue, max = float.MinValue;
        for (var y = 0; y < S; y++) for (var x = 0; x < S; x++) { var v = mask[0, 0, y, x]; min = Math.Min(min, v); max = Math.Max(max, v); }
        var maskBytes = new byte[S * S];
        for (var y = 0; y < S; y++) for (var x = 0; x < S; x++)
            maskBytes[y * S + x] = (byte)Math.Clamp((mask[0, 0, y, x] - min) / Math.Max(max - min, 1e-6f) * 255, 0, 255);

        using var alpha = new MagickImage();
        alpha.ReadPixels(maskBytes, new PixelReadSettings(S, S, StorageType.Char, "R"));
        alpha.Resize(new MagickGeometry(original.Width, original.Height) { IgnoreAspectRatio = true });
        alpha.ColorSpace = ColorSpace.Gray;
        original.Alpha(AlphaAction.Set);
        original.Composite(alpha, CompositeOperator.CopyAlpha);
        original.Format = MagickFormat.Png;
        original.Write(outputPng);
    }
}

/// UltraFace RFB-320 (~1 MB, MIT): fast face boxes for Blur Faces / Redact.
public sealed class OnnxFaceDetector(string modelPath) : IFaceDetector
{
    readonly Lazy<InferenceSession> session = new(() => new InferenceSession(modelPath));

    public List<(int X, int Y, int W, int H)> Detect(byte[] bgra, int width, int height)
    {
        const int W = 320, H = 240;
        var tensor = new DenseTensor<float>(new[] { 1, 3, H, W });
        for (var y = 0; y < H; y++)
        for (var x = 0; x < W; x++)
        {
            var sx = x * width / W; var sy = y * height / H;
            var i = (sy * width + sx) * 4;
            tensor[0, 0, y, x] = (bgra[i + 2] - 127f) / 128f;
            tensor[0, 1, y, x] = (bgra[i + 1] - 127f) / 128f;
            tensor[0, 2, y, x] = (bgra[i] - 127f) / 128f;
        }
        var name = session.Value.InputMetadata.Keys.First();
        using var results = session.Value.Run(new[] { NamedOnnxValue.CreateFromTensor(name, tensor) });
        var scores = results.First(r => r.Name == "scores").AsTensor<float>();
        var boxes = results.First(r => r.Name == "boxes").AsTensor<float>();
        var found = new List<(float Score, float X1, float Y1, float X2, float Y2)>();
        for (var k = 0; k < scores.Dimensions[1]; k++)
            if (scores[0, k, 1] > 0.7f) found.Add((scores[0, k, 1], boxes[0, k, 0], boxes[0, k, 1], boxes[0, k, 2], boxes[0, k, 3]));
        // Non-maximum suppression.
        var kept = new List<(float Score, float X1, float Y1, float X2, float Y2)>();
        foreach (var b in found.OrderByDescending(f => f.Score))
            if (kept.All(k => Iou(k, b) < 0.3f)) kept.Add(b);
        return kept.Select(b => ((int)(b.X1 * width), (int)(b.Y1 * height), (int)((b.X2 - b.X1) * width), (int)((b.Y2 - b.Y1) * height))).ToList();
    }

    static float Iou((float, float X1, float Y1, float X2, float Y2) a, (float, float X1, float Y1, float X2, float Y2) b)
    {
        float ix = Math.Max(0, Math.Min(a.X2, b.X2) - Math.Max(a.X1, b.X1)), iy = Math.Max(0, Math.Min(a.Y2, b.Y2) - Math.Max(a.Y1, b.Y1));
        var inter = ix * iy;
        return inter / ((a.X2 - a.X1) * (a.Y2 - a.Y1) + (b.X2 - b.X1) * (b.Y2 - b.Y1) - inter + 1e-6f);
    }
}

/// Whisper (ggml model, e.g. ggml-base.en.bin) via whisper.cpp: word timings for Bleep, text for summaries.
public sealed class WhisperSpeech(string modelPath) : ISpeech
{
    public List<(string Word, double Start, double End)> Transcribe(string wav16kMono)
    {
        using var factory = WhisperFactory.FromPath(modelPath);
        using var processor = factory.CreateBuilder().WithLanguage("en").WithTokenTimestamps().SplitOnWord().Build();
        using var stream = File.OpenRead(wav16kMono);
        var words = new List<(string, double, double)>();
        var job = Job.Current;
        var task = Task.Run(async () =>
        {
            await foreach (var seg in processor.ProcessAsync(stream))
            {
                if (job?.IsCancelled == true) break;
                var text = seg.Text.Trim();
                if (text.Length > 0) words.Add((text, seg.Start.TotalSeconds, seg.End.TotalSeconds));
            }
        });
        task.GetAwaiter().GetResult();
        Job.CheckCancelled();
        return words;
    }
}
