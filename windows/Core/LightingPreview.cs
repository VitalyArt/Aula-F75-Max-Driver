using static System.Math;

namespace Aula;

// Keep the phase, spatial coordinates and noise in sync with AulaCore/LightingEffectRenderer.swift.
public static class LightingPreview
{
    static double Fract(double v) => v - Floor(v);
    static double Hash(double x, double y, double z) =>
        Fract(Sin(x * 12.9898 + y * 78.233 + z * 37.719) * 43758.5453);
    static double Ring(double v) => Pow(.5 + .5 * Cos(Tau * v), 3);
    static double Distance(double x, double y) => Sqrt(x * x + y * y * .16);

    public static int Hue(double t)
    {
        int Channel(double v) => (int)Round(255 * Clamp(Abs(Fract(v) * 6 - 3) - 1, 0, 1));
        return Channel(t) << 16 | Channel(t + 2d / 3) << 8 | Channel(t + 1d / 3);
    }

    public static int Sample(Light light, double x, double y, double seconds)
    {
        double p = seconds * (.15 + Clamp((int)light.Speed, 1, 5) * .15);
        double a = light.Direction switch { 1 => y, 2 => 1 - x, 3 => 1 - y, _ => x };
        double r = Distance(x - .5, y - .5);
        double hue = x, intensity = 1;
        switch (light.Mode)
        {
            case 0: return 0;
            case 1: hue = x * .85; break;
            case 2:
            case 3:
                double press = p * 1.5 + Hash(x, y, 7) * 8;
                double flash = Hash(x, y, Floor(press)) > .82 ? Pow(1 - Fract(press), 2) : 0;
                intensity = light.Mode == 2 ? flash : 1 - flash;
                break;
            case 4:
                double cycle = p * 3 + Hash(x, y, 3) * 5;
                hue = Hash(x, y, Floor(p * 6));
                intensity = Hash(x, y, Floor(cycle)) > .55 ? 1 - Fract(cycle) * .7 : .08;
                break;
            case 5:
            case 14:
                bool up = light.Mode == 14;
                intensity = Pow(Fract((up ? 1 - y : y) - p * 1.5 + Hash(Floor(x * 16), up ? 1 : 0, 0)), 4);
                break;
            case 6: break;
            case 7: hue = Floor(p * .5) * .17; intensity = .5 - .5 * Cos(p * PI); break;
            case 8: hue = p * .25; break;
            case 9: hue = r - p; intensity = Ring(hue * 2); break;
            case 10: hue = a - p; intensity = Ring(hue * 1.5); break;
            case 11: hue = a - p; break;
            case 12: hue = Atan2(y - .5, x - .5) / Tau + p * .5; break;
            case 13:
                hue = Fract(p * .5);
                intensity = Max(0, 1 - Abs(r - hue * .9) * 8) * (1 - hue * .6);
                break;
            case 15:
                intensity = 0;
                for (int drop = 0; drop < 3; drop++)
                {
                    double time = p * .6 + drop / 3d;
                    double index = Floor(time);
                    double d = Distance(x - Hash(index, drop, 11), y - Hash(index, drop, 13));
                    double strength = Max(0, 1 - Abs(d - Fract(time) * .6) * 14) * (1 - Fract(time));
                    if (strength <= intensity) continue;
                    intensity = strength;
                    hue = Hash(index, drop, 17);
                }
                break;
            case 16: hue = (a + (light.Direction % 2 == 0 ? y : x) * .5) * .7 - p; break;
            case 17: hue = Floor(p) * .23; intensity = Pow(1 - Fract(p), 2); break;
            case 18: hue = a * .6 + y * Sin(p * PI) * .5; break;
            case 19: hue = .5 - .5 * Cos(p * PI); intensity = Max(0, 1 - Abs(a - hue) * 6); break;
            default: hue = x - seconds * .1; break;
        }
        int rgb = light.Rainbow ? Hue(hue) : light.Color;
        double scale = intensity * Clamp((int)light.Level, 1, 5) / 5;
        int Channel(int shift) => (int)Round(((rgb >> shift) & 255) * scale);
        return Channel(16) << 16 | Channel(8) << 8 | Channel(0);
    }
}
