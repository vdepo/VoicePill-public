using System;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Media;

namespace VoicePill.Windows;

internal sealed class PillWindow : Window
{
    private readonly TextBlock label;
    private readonly Border dot;
    private readonly Border surface;

    internal PillWindow()
    {
        Title = "VoicePill";
        ShowActivated = false;
        ShowInTaskbar = false;
        Topmost = true;
        Focusable = false;
        IsHitTestVisible = false;
        WindowStyle = WindowStyle.None;
        ResizeMode = ResizeMode.NoResize;
        AllowsTransparency = true;
        Background = Brushes.Transparent;
        SizeToContent = SizeToContent.WidthAndHeight;

        label = new TextBlock
        {
            FontSize = 14,
            FontWeight = FontWeights.SemiBold,
            Foreground = Brushes.White,
            VerticalAlignment = VerticalAlignment.Center
        };
        dot = new Border
        {
            Width = 8, Height = 8,
            CornerRadius = new CornerRadius(4),
            VerticalAlignment = VerticalAlignment.Center,
            Margin = new Thickness(0, 0, 10, 0)
        };
        var row = new StackPanel { Orientation = Orientation.Horizontal };
        row.Children.Add(dot);
        row.Children.Add(label);
        surface = new Border
        {
            Background = new SolidColorBrush(Color.FromRgb(26, 29, 37)),
            BorderBrush = new SolidColorBrush(Color.FromRgb(76, 80, 94)),
            BorderThickness = new Thickness(1),
            CornerRadius = new CornerRadius(20),
            Padding = new Thickness(16, 9, 17, 9),
            Child = row
        };
        Content = surface;
    }

    protected override void OnSourceInitialized(EventArgs e)
    {
        base.OnSourceInitialized(e);
        var handle = new WindowInteropHelper(this).Handle;
        var style = NativeMethods.GetWindowLongPtr(handle, NativeMethods.ExtendedStyle);
        NativeMethods.SetWindowLongPtr(handle, NativeMethods.ExtendedStyle,
            style | NativeMethods.NoActivate | NativeMethods.ToolWindow);
    }

    internal void Display(string text, bool recording = false)
    {
        label.Text = text;
        dot.Background = new SolidColorBrush(recording ? Color.FromRgb(255, 104, 119) : Color.FromRgb(137, 161, 255));
        var workArea = SystemParameters.WorkArea;
        surface.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
        Left = workArea.Left + (workArea.Width - surface.DesiredSize.Width) / 2;
        Top = workArea.Bottom - surface.DesiredSize.Height - 28;
        Show();
    }
}
