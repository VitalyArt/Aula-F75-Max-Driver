namespace Aula;

sealed class FlowPanel : Panel
{
    Windows.Foundation.Size Layout(double width, bool arrange)
    {
        double x = 0, y = 0, height = 0, used = 0;
        foreach (var child in Children)
        {
            if (child.Visibility == Visibility.Collapsed) continue;
            if (!arrange) child.Measure(new Windows.Foundation.Size(width, double.PositiveInfinity));
            var size = child.DesiredSize;
            if (x > 0 && x + size.Width > width)
            {
                x = 0;
                y += height + 10;
                height = 0;
            }
            if (arrange) child.Arrange(new Windows.Foundation.Rect(x, y, size.Width, size.Height));
            height = Math.Max(height, size.Height);
            used = Math.Max(used, x + size.Width);
            x += size.Width + 10;
        }
        return new Windows.Foundation.Size(used, y + height);
    }

    protected override Windows.Foundation.Size MeasureOverride(Windows.Foundation.Size availableSize) =>
        Layout(availableSize.Width, false);

    protected override Windows.Foundation.Size ArrangeOverride(Windows.Foundation.Size finalSize)
    {
        Layout(finalSize.Width, true);
        return finalSize;
    }
}

sealed partial class Shell
{
    static FlowPanel Flow(params UIElement[] children)
    {
        var panel = new FlowPanel();
        foreach (var child in children) panel.Children.Add(child);
        return panel;
    }
}
