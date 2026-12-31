using NAudio.Dsp;
namespace Aula;

// Keep only the most recent spectrum. No captured audio is stored on disk.
sealed class Music
{
    const int Size = 2048;
    readonly Complex[] samples = new Complex[Size];
    int position;
    volatile double[] bands = new double[16];
    readonly Queue<double[]> history = new();
    double ceiling = .002;

    public void Feed(byte[] buffer, int length, int channels, int rate)
    {
        for (int i = 0; i + 4 * channels <= length; i += 4 * channels)
        {
            float sum = 0;
            for (int ch = 0; ch < channels; ch++)
                sum += BitConverter.ToSingle(buffer, i + 4 * ch);
            samples[position].X = sum / channels * (float)FastFourierTransform.HannWindow(position, Size);
            samples[position++].Y = 0;
            if (position < Size)
                continue;
            position = 0;
            FastFourierTransform.FFT(true, 11, samples);
            double[] next = new double[16];
            for (int bin = 2; bin < Size / 2; bin++)
            {
                var s = samples[bin];
                int band = Math.Clamp((int)(2 * Math.Log2(bin * rate / (Size * 50d))), 0, 15);
                next[band] = Math.Max(next[band], Math.Sqrt(s.X * s.X + s.Y * s.Y));
            }
            ceiling = Math.Max(.002, Math.Max(next.Max(), ceiling * .96));
            bands = next.Select(a => Math.Sqrt(a / ceiling)).ToArray();
        }
    }
    public Dictionary<int, int> Frame(int effect, bool demo = false)
    {
        double time = Environment.TickCount64 / 1000d;
        double[] v = demo ? Enumerable.Range(0, 16).Select(i => .45 + .4 * Math.Sin(4 * time + i * .72)).ToArray() : bands;
        history.Enqueue(v);
        if (history.Count > 6)
            history.Dequeue();
        var rows = history.Reverse().ToArray();
        double bass = v.Take(4).Max(), power = v.Average();
        var colors = new Dictionary<int, int>();
        foreach (int id in Packets.Leds)
        {
            int x = Math.Min(15, id % 18), y = Math.Min(5, id / 18);
            double r = Math.Sqrt((x - 7.5) * (x - 7.5) + 4 * (y - 2.5) * (y - 2.5));
            double s = effect switch
            {
                0 => power + bass * Math.Cos(x * .55 - time * 6),
                1 => v[x] * 6 - (5 - y),
                2 => bass * (1 + Math.Cos(r - time * 8)) * .6,
                3 => v[x / 4 * 4],
                4 => rows[Math.Min(rows.Length - 1, y)][x],
                _ => power * (1 + .45 * Math.Sin(time * 5 + x) + .45 * Math.Cos(y + time * 2))
            };
            int rgb = LightingPreview.Hue(1 + time * .08 + x / 24d + y * .04);
            double a = Math.Clamp(s, 0, 1);
            colors[id] = ((int)((rgb >> 16) * a) << 16) | ((int)(((rgb >> 8) & 255) * a) << 8) | (int)((rgb & 255) * a);
        }
        return colors;
    }
}
