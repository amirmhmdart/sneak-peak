param(
    [string]$Folder,
    [switch]$SmokeTest
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms
. (Join-Path $PSScriptRoot 'DesignPreviews.ps1')
Add-Type -Path (Join-Path $PSScriptRoot 'PsdComposite.cs')

[xml]$layout = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Sneak Peak" Width="880" Height="640" MinWidth="520" MinHeight="400"
        WindowStartupLocation="CenterScreen" Background="#141619" Foreground="#F1F2F4"
        FontFamily="Segoe UI" FontSize="15">
  <Window.Icon>
    <DrawingImage>
      <DrawingImage.Drawing>
        <DrawingGroup>
          <GeometryDrawing Brush="#BDFB64">
            <GeometryDrawing.Geometry>
              <RectangleGeometry Rect="0,0,32,32" RadiusX="8" RadiusY="8"/>
            </GeometryDrawing.Geometry>
          </GeometryDrawing>
          <GeometryDrawing Brush="#131815" Geometry="M4,16 C10,5 22,5 28,16 C22,27 10,27 4,16 Z M9,16 C13,22 19,22 23,16 C19,10 13,10 9,16 Z"/>
          <GeometryDrawing Brush="#131815">
            <GeometryDrawing.Geometry>
              <EllipseGeometry Center="16,16" RadiusX="2.5" RadiusY="2.5"/>
            </GeometryDrawing.Geometry>
          </GeometryDrawing>
        </DrawingGroup>
      </DrawingImage.Drawing>
    </DrawingImage>
  </Window.Icon>
  <Window.Resources>
    <Style TargetType="Button">
      <Setter Property="Background" Value="#BDFB64"/>
      <Setter Property="Foreground" Value="#172013"/>
      <Setter Property="Padding" Value="16,8"/>
      <Setter Property="BorderThickness" Value="0"/>
      <Setter Property="Cursor" Value="Hand"/>
    </Style>
  </Window.Resources>
  <Grid>
    <DockPanel x:Name="Browser" Margin="32">
      <StackPanel DockPanel.Dock="Top" Margin="0,0,0,20">
        <DockPanel>
          <Button x:Name="Browse" DockPanel.Dock="Right" VerticalAlignment="Center" Content="Choose folder"/>
          <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
            <Border Width="44" Height="44" Background="#BDFB64" CornerRadius="11" Margin="0,0,13,0">
              <Viewbox Margin="8">
                <Canvas Width="28" Height="28">
                  <Path Fill="#131815" Data="M2,14 C8,3 20,3 26,14 C20,25 8,25 2,14 Z M7,14 C11,20 17,20 21,14 C17,8 11,8 7,14 Z"/>
                  <Ellipse Width="5" Height="5" Canvas.Left="11.5" Canvas.Top="11.5" Fill="#131815"/>
                </Canvas>
              </Viewbox>
            </Border>
            <TextBlock Text="Sneak Peak" FontSize="34" FontWeight="SemiBold" VerticalAlignment="Center"/>
          </StackPanel>
        </DockPanel>
        <TextBlock x:Name="FolderLabel" Margin="0,8,0,0" Foreground="#ADB2B9" TextTrimming="CharacterEllipsis"
                   Text="Choose a folder to preview your files"/>
      </StackPanel>
      <DockPanel DockPanel.Dock="Bottom" Margin="0,14,0,0">
        <Button x:Name="EnableExplorer" DockPanel.Dock="Right" Content="Enable Explorer thumbnails"/>
        <TextBlock Foreground="#ADB2B9" VerticalAlignment="Center" Text="Space or double-click to preview"/>
      </DockPanel>
      <ListBox x:Name="Files" Background="#1D2025" Foreground="#F1F2F4" BorderThickness="0"
               HorizontalContentAlignment="Stretch" ScrollViewer.HorizontalScrollBarVisibility="Disabled">
        <ListBox.ItemTemplate>
          <DataTemplate>
            <Grid Margin="12,8">
              <Grid.ColumnDefinitions>
                <ColumnDefinition Width="64"/>
                <ColumnDefinition Width="*"/>
              </Grid.ColumnDefinitions>
              <TextBlock Text="{Binding Type}" Foreground="#BDFB64" FontFamily="Consolas"/>
              <TextBlock Grid.Column="1" Text="{Binding Name}" TextTrimming="CharacterEllipsis" ToolTip="{Binding FullName}"/>
            </Grid>
          </DataTemplate>
        </ListBox.ItemTemplate>
      </ListBox>
    </DockPanel>
    <Grid x:Name="Preview" Background="#141619" Visibility="Collapsed" Margin="24">
      <Grid.RowDefinitions>
        <RowDefinition Height="Auto"/>
        <RowDefinition Height="*"/>
        <RowDefinition Height="Auto"/>
      </Grid.RowDefinitions>
      <DockPanel Margin="0,0,0,12">
        <Button x:Name="Close" DockPanel.Dock="Right" Content="Close" Margin="12,0,0,0"/>
        <TextBlock x:Name="PreviewTitle" FontSize="20" TextTrimming="CharacterEllipsis" VerticalAlignment="Center"/>
      </DockPanel>
      <Border Grid.Row="1" Background="#101113">
        <Grid>
          <Image x:Name="Artwork" Stretch="Uniform"/>
          <TextBlock x:Name="PreviewError" TextWrapping="Wrap" Margin="24" TextAlignment="Center"
                     HorizontalAlignment="Center" VerticalAlignment="Center"/>
        </Grid>
      </Border>
      <DockPanel Grid.Row="2" Margin="0,12,0,0">
        <TextBlock x:Name="PreviewDetails" DockPanel.Dock="Right" Foreground="#ADB2B9"/>
        <TextBlock Foreground="#ADB2B9" Text="Left / Right to browse   |   Space / Esc to close"/>
      </DockPanel>
    </Grid>
  </Grid>
</Window>
'@
$window = [Windows.Markup.XamlReader]::Load([System.Xml.XmlNodeReader]::new($layout))
$files = $window.FindName('Files')
$preview = $window.FindName('Preview')
$artwork = $window.FindName('Artwork')
$browserState = $window.WindowState

function Set-Folder([string]$Path) {
    $window.FindName('FolderLabel').Text = $Path
    $files.ItemsSource = @(
        Get-ChildItem -LiteralPath $Path -File -Recurse |
            Where-Object Extension -in '.psd', '.psb', '.ai', '.pdf' |
            Sort-Object FullName |
            Select-Object Name, FullName, @{Name='Type'; Expression={$_.Extension.TrimStart('.').ToUpperInvariant()}}
    )
    if ($files.Items.Count -gt 0) { $files.SelectedIndex = 0 }
    else { $window.FindName('FolderLabel').Text = "$Path  |  No supported files found" }
}

function Read-PreviewImage($File) {
    $temporaryPath = $null
    $stream = $null
    try {
        if ($File.Type -in 'PSD', 'PSB') {
            $bytes = Get-PsdThumbnail $File.FullName
            $stream = [IO.MemoryStream]::new($bytes)
        } else {
            $temporaryPath = [IO.Path]::GetTempFileName()
            Save-PdfThumbnail $File.FullName $temporaryPath 1800
            $stream = [IO.File]::OpenRead($temporaryPath)
        }
        $bitmap = [Windows.Media.Imaging.BitmapImage]::new()
        $bitmap.BeginInit()
        $bitmap.CacheOption = [Windows.Media.Imaging.BitmapCacheOption]::OnLoad
        $bitmap.StreamSource = $stream
        $bitmap.EndInit()
        $bitmap.Freeze()
        $bitmap
    } finally {
        if ($stream) { $stream.Dispose() }
        if ($temporaryPath) { [IO.File]::Delete($temporaryPath) }
    }
}

function Read-PsdComposite([string]$Path) {
    [int]$width = 0
    [int]$height = 0
    $pixels = [PsdComposite]::Read($Path, [ref]$width, [ref]$height)
    [Windows.Media.Imaging.BitmapSource]::Create(
        $width, $height, 96, 96, [Windows.Media.PixelFormats]::Rgb24,
        $null, $pixels, ($width * 3)
    )
}

function Show-Preview {
    $file = $files.SelectedItem
    if (-not $file) { return }
    $window.FindName('PreviewTitle').Text = $file.Name
    $window.FindName('PreviewDetails').Text = ''
    $window.FindName('PreviewError').Text = ''
    $artwork.Source = $null
    if ($preview.Visibility -ne 'Visible') { $script:browserState = $window.WindowState }
    $window.FindName('Browser').Visibility = 'Collapsed'
    $preview.Visibility = 'Visible'
    $window.WindowState = 'Maximized'
    try {
        $isThumbnail = $file.Type -in 'PSD', 'PSB'
        $bitmap = $null
        if ($file.Type -eq 'PSD') {
            try {
                $bitmap = Read-PsdComposite $file.FullName
                $isThumbnail = $false
            } catch {
                $bitmap = Read-PreviewImage $file
            }
        }
        if (-not $bitmap) { $bitmap = Read-PreviewImage $file }
        $artwork.Source = $bitmap
        $artwork.StretchDirection = if ($isThumbnail) { 'DownOnly' } else { 'Both' }
        $window.FindName('PreviewDetails').Text = if ($isThumbnail) {
            "Embedded thumbnail  |  $($bitmap.PixelWidth) x $($bitmap.PixelHeight)"
        } elseif ($file.Type -eq 'PSD') {
            "$($bitmap.PixelWidth) x $($bitmap.PixelHeight)"
        } else { 'Page 1' }
    } catch {
        $window.FindName('PreviewError').Text = $_.Exception.GetBaseException().Message
    }
}

function Close-Preview {
    $artwork.Source = $null
    $preview.Visibility = 'Collapsed'
    $window.FindName('Browser').Visibility = 'Visible'
    $window.WindowState = $browserState
    $files.ScrollIntoView($files.SelectedItem)
    $null = $files.Focus()
}

$window.FindName('Browse').Add_Click({
    $picker = [Windows.Forms.FolderBrowserDialog]::new()
    try {
        if ($picker.ShowDialog() -eq [Windows.Forms.DialogResult]::OK) {
            Set-Folder $picker.SelectedPath
            $null = $files.Focus()
        }
    } finally { $picker.Dispose() }
})
$window.FindName('EnableExplorer').Add_Click({
    try {
        $setup = Join-Path $PSScriptRoot 'Enable-SneakPeekThumbnails.ps1'
        $message = & $setup
        $null = [Windows.MessageBox]::Show($window, ($message -join [Environment]::NewLine), 'Sneak Peak')
    } catch {
        $null = [Windows.MessageBox]::Show($window, $_.Exception.GetBaseException().Message, 'Sneak Peak')
    }
})
$window.FindName('Close').Add_Click({ Close-Preview })
$files.Add_MouseDoubleClick({
    param($sender, $event)
    if ($event.OriginalSource -is [Windows.FrameworkElement] -and $event.OriginalSource.DataContext.FullName) {
        Show-Preview
    }
})
$window.Add_PreviewKeyDown({
    param($sender, $event)
    if ($preview.Visibility -eq 'Visible') {
        switch ($event.Key) {
            { $_ -in 'Space', 'Escape' } {
                $event.Handled = $true
                if (-not $event.IsRepeat) { Close-Preview }
            }
            'Left' {
                $event.Handled = $true
                if ($files.SelectedIndex -gt 0) { $files.SelectedIndex--; Show-Preview }
            }
            'Right' {
                $event.Handled = $true
                if ($files.SelectedIndex + 1 -lt $files.Items.Count) { $files.SelectedIndex++; Show-Preview }
            }
        }
    } elseif ($event.Key -eq 'Space' -and $files.IsKeyboardFocusWithin) {
        $event.Handled = $true
        if (-not $event.IsRepeat) { Show-Preview }
    }
})
if ($Folder -and (Test-Path -LiteralPath $Folder -PathType Container)) { Set-Folder $Folder }
$window.Add_Loaded({ $null = $files.Focus() })
if ($SmokeTest) {
    if ($files.Items.Count -eq 0) { throw 'No supported test files found.' }
    for ($index = 0; $index -lt $files.Items.Count; $index++) {
        $files.SelectedIndex = $index
        Show-Preview
        if (-not $artwork.Source) { throw $window.FindName('PreviewError').Text }
        [pscustomobject]@{ File = $files.SelectedItem.Name; Width = $artwork.Source.PixelWidth; Height = $artwork.Source.PixelHeight }
        Close-Preview
    }
} else { $null = $window.ShowDialog() }
