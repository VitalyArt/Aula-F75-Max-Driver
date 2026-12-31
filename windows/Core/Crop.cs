namespace Aula;

public readonly record struct Crop(double X, double Y, double Zoom)
{
    public (int Left, int Top, int Size) Bounds(int width, int height)
    {
        int size = Math.Max(1, (int)Math.Round(Math.Min(width, height) / Math.Clamp(Zoom, 1, 5)));
        return ((int)Math.Round((width - size) * Math.Clamp(X, 0, 1)),
            (int)Math.Round((height - size) * Math.Clamp(Y, 0, 1)), size);
    }
}
