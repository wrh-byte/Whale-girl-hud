param(
  [Parameter(Mandatory=$true)][string]$ImagePath,
  [Parameter(Mandatory=$true)][string]$StateUrl,
  [int]$ParentPid = 0,
  [string]$LogPath = ''
)

$ErrorActionPreference = 'Stop'

function Write-Log([string]$text) {
  if ([string]::IsNullOrEmpty($LogPath)) { return }
  try { Add-Content -LiteralPath $LogPath -Value $text -Encoding UTF8 } catch {}
}

try {
  Add-Type -AssemblyName PresentationFramework
  Add-Type -AssemblyName PresentationCore
  Add-Type -AssemblyName WindowsBase

  $script:stateUrl = $StateUrl
  $script:parentPid = $ParentPid
  $script:state = $null
  $script:bubbleShown = $false
  $script:runningState = $null
  $script:todoShown = $false
  $script:todos = @()
  $script:todosFile = ''
  $script:pinned = $false
  $script:menuWindow = $null
  $script:menuShown = $false
  $script:todoMenuLabel = $null
  $script:pinMenuLabel = $null

  $stateDir = Join-Path $env:LOCALAPPDATA 'whale-girl-hud'
  $script:positionFile = ''
  try {
    if (-not (Test-Path -LiteralPath $stateDir)) {
      New-Item -ItemType Directory -Path $stateDir -Force | Out-Null
    }
    $script:positionFile = Join-Path $stateDir 'pet-window.json'
    $script:todosFile = Join-Path $stateDir 'todos.json'
  } catch {}

  $brushWhite = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#FFF4F7FF')
  $brushMuted = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#FFAAB4C8')
  $brushGreen = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#FF7FE0A3')
  $fontFamily = [System.Windows.Media.FontFamily]::new('Microsoft YaHei UI')

  function Get-VirtualBounds {
    return [PSCustomObject]@{
      Left = [double][System.Windows.SystemParameters]::VirtualScreenLeft
      Top = [double][System.Windows.SystemParameters]::VirtualScreenTop
      Width = [double][System.Windows.SystemParameters]::VirtualScreenWidth
      Height = [double][System.Windows.SystemParameters]::VirtualScreenHeight
    }
  }

  function Save-Position {
    if ([string]::IsNullOrEmpty($script:positionFile)) { return }
    try {
      $value = [PSCustomObject]@{
        left = [double]$script:win.Left
        top = [double]$script:win.Top
        pinned = [bool]$script:pinned
      }
      $value | ConvertTo-Json -Compress | Set-Content -LiteralPath $script:positionFile -Encoding UTF8
    } catch {}
  }

  function New-Text([string]$text, [double]$size, $brush) {
    $block = New-Object System.Windows.Controls.TextBlock
    $block.Text = $text
    $block.FontSize = $size
    $block.Foreground = $brush
    $block.FontFamily = $fontFamily
    return $block
  }

  function Update-Motion([bool]$running) {
    if ($script:runningState -eq $running) { return }
    $script:runningState = $running
    $halfCycle = if ($running) { 1600 } else { 3200 }
    $float = New-Object System.Windows.Media.Animation.DoubleAnimation
    $float.From = 0.0
    $float.To = -7.0
    $float.Duration = [System.Windows.Duration]::new([TimeSpan]::FromMilliseconds($halfCycle))
    $float.AutoReverse = $true
    $float.RepeatBehavior = [System.Windows.Media.Animation.RepeatBehavior]::Forever
    $ease = New-Object System.Windows.Media.Animation.SineEase
    $ease.EasingMode = [System.Windows.Media.Animation.EasingMode]::EaseInOut
    $float.EasingFunction = $ease
    $script:floatTransform.BeginAnimation([System.Windows.Media.TranslateTransform]::YProperty, $float)
    if ($running) {
      $script:liveDot.Visibility = [System.Windows.Visibility]::Visible
      $pulse = New-Object System.Windows.Media.Animation.DoubleAnimation
      $pulse.From = 1.0
      $pulse.To = 0.35
      $pulse.Duration = [System.Windows.Duration]::new([TimeSpan]::FromMilliseconds(800))
      $pulse.AutoReverse = $true
      $pulse.RepeatBehavior = [System.Windows.Media.Animation.RepeatBehavior]::Forever
      $script:liveDot.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $pulse)
    } else {
      $script:liveDot.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $null)
      $script:liveDot.Opacity = 1.0
      $script:liveDot.Visibility = [System.Windows.Visibility]::Collapsed
    }
  }

  function Update-StateText {
    $phase = 'unavailable'
    $balance = 'Unavailable'
    $bonus = ''
    $running = $false
    $updatedAt = 0
    if ($null -ne $script:state) {
      if ($null -ne $script:state.phase) { $phase = [string]$script:state.phase }
      if ($null -ne $script:state.balance) { $balance = [string]$script:state.balance }
      if ($null -ne $script:state.bonus) { $bonus = [string]$script:state.bonus }
      if ($null -ne $script:state.running) { $running = [bool]$script:state.running }
      if ($null -ne $script:state.updatedAt) { $updatedAt = [long]$script:state.updatedAt }
    }
    switch ($phase) {
      'ready' {
        $script:balanceText.Text = 'Credit ' + $balance
        $script:balanceText.Foreground = $brushWhite
      }
      'signed-out' {
        $script:balanceText.Text = 'Signed out'
        $script:balanceText.Foreground = $brushMuted
      }
      'loading' {
        $script:balanceText.Text = 'Loading…'
        $script:balanceText.Foreground = $brushMuted
      }
      default {
        $script:balanceText.Text = 'Credit unavailable'
        $script:balanceText.Foreground = $brushMuted
      }
    }
    if ([string]::IsNullOrEmpty($bonus)) {
      $script:bonusText.Visibility = [System.Windows.Visibility]::Collapsed
    } else {
      $script:bonusText.Text = $bonus
      $script:bonusText.Visibility = [System.Windows.Visibility]::Visible
    }
    if ($running) {
      $script:statusText.Text = '● Working'
      $script:statusText.Foreground = $brushGreen
    } else {
      $script:statusText.Text = '○ Idle'
      $script:statusText.Foreground = $brushMuted
    }
    Update-Motion $running
    if ($updatedAt -gt 0) {
      $script:updatedText.Text = 'Updated ' + [DateTimeOffset]::FromUnixTimeMilliseconds($updatedAt).LocalDateTime.ToString('HH:mm')
      $script:updatedText.Visibility = [System.Windows.Visibility]::Visible
    } else {
      $script:updatedText.Text = ''
      $script:updatedText.Visibility = [System.Windows.Visibility]::Collapsed
    }
  }

  function Update-State {
    try {
      $script:state = Invoke-RestMethod -Uri $script:stateUrl -TimeoutSec 3
    } catch {
      $script:state = $null
    }
    Update-StateText
  }

  function Position-Bubble {
    $bounds = Get-VirtualBounds
    $bubbleWidth = [Math]::Max(120.0, [double]$script:bubble.ActualWidth)
    $bubbleHeight = [Math]::Max(60.0, [double]$script:bubble.ActualHeight)
    $left = [double]$script:win.Left + ((190.0 - $bubbleWidth) / 2.0)
    $top = [double]$script:win.Top - $bubbleHeight - 10.0
    if ($top -lt ($bounds.Top + 4.0)) {
      $top = [double]$script:win.Top + 310.0 + 10.0
    }
    $left = [Math]::Max($bounds.Left + 4.0, [Math]::Min($left, $bounds.Left + $bounds.Width - $bubbleWidth - 4.0))
    $top = [Math]::Max($bounds.Top + 4.0, [Math]::Min($top, $bounds.Top + $bounds.Height - $bubbleHeight - 4.0))
    $script:bubble.Left = $left
    $script:bubble.Top = $top
  }

  function Hide-Bubble {
    if ($script:bubbleShown) {
      $script:bubble.Hide()
    }
    $script:bubbleShown = $false
    $script:hideTimer.Stop()
  }

  function Show-Bubble {
    Update-State
    $script:bubble.Show()
    $script:bubble.UpdateLayout()
    Position-Bubble
    $script:bubbleShown = $true
    $script:hideTimer.Stop()
    $script:hideTimer.Start()
  }

  # ---- to-do persistence and actions ----
  function Load-Todos {
    $script:todos = @()
    if ([string]::IsNullOrEmpty($script:todosFile) -or -not (Test-Path -LiteralPath $script:todosFile)) { return }
    try {
      $data = Get-Content -LiteralPath $script:todosFile -Raw | ConvertFrom-Json
      if ($null -eq $data) { return }
      $loaded = @()
      foreach ($item in @($data.items)) {
        if ($null -eq $item) { continue }
        $text = [string]$item.text
        if ([string]::IsNullOrWhiteSpace($text)) { continue }
        $itemId = [string]$item.id
        if ([string]::IsNullOrEmpty($itemId)) { $itemId = [Guid]::NewGuid().ToString('N') }
        $loaded += [PSCustomObject]@{ id = $itemId; text = $text }
      }
      $script:todos = $loaded
    } catch {
      $script:todos = @()
    }
  }

  function Save-Todos {
    if ([string]::IsNullOrEmpty($script:todosFile)) { return }
    try {
      $items = @()
      foreach ($todo in @($script:todos)) {
        $items += [PSCustomObject]@{ id = [string]$todo.id; text = [string]$todo.text }
      }
      $payload = [PSCustomObject]@{ version = 1; items = $items }
      $payload | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $script:todosFile -Encoding UTF8
    } catch {}
  }

  function Rebuild-TodoList {
    if ($null -eq $script:todoItems) { return }
    $script:todoItems.Children.Clear()
    if (@($script:todos).Count -eq 0) {
      $empty = New-Text 'No tasks yet' 11 $brushMuted
      $empty.Margin = [System.Windows.Thickness]::new(0, 4, 0, 2)
      $script:todoItems.Children.Add($empty) | Out-Null
      return
    }
    foreach ($todo in @($script:todos)) {
      $check = New-Object System.Windows.Controls.CheckBox
      $check.Foreground = $brushWhite
      $check.FontFamily = $fontFamily
      $check.FontSize = 12
      $check.Margin = [System.Windows.Thickness]::new(0, 3, 0, 3)
      $check.Tag = [string]$todo.id
      $check.VerticalContentAlignment = [System.Windows.VerticalAlignment]::Center
      $label = New-Object System.Windows.Controls.TextBlock
      $label.Text = [string]$todo.text
      $label.TextWrapping = [System.Windows.TextWrapping]::Wrap
      $label.MaxWidth = 220
      $label.Foreground = $brushWhite
      $label.FontFamily = $fontFamily
      $check.Content = $label
      $check.Add_Checked({
        param($sender, $event)
        Complete-Todo ([string]$sender.Tag)
      })
      $script:todoItems.Children.Add($check) | Out-Null
    }
  }

  function Add-Todo {
    if ($null -eq $script:todoInput) { return }
    $text = [string]$script:todoInput.Text
    if ([string]::IsNullOrWhiteSpace($text)) { return }
    $text = $text.Trim()
    if ($text.Length -gt 200) { $text = $text.Substring(0, 200) }
    $item = [PSCustomObject]@{
      id = [Guid]::NewGuid().ToString('N')
      text = $text
    }
    $script:todos = @($script:todos) + $item
    $script:todoInput.Text = ''
    Save-Todos
    Rebuild-TodoList
    if ($script:todoShown) {
      $script:todoWindow.UpdateLayout()
      Position-Todo
    }
    $script:todoInput.Focus() | Out-Null
  }

  function Complete-Todo([string]$itemId) {
    $remaining = @()
    foreach ($todo in @($script:todos)) {
      if ([string]$todo.id -ne $itemId) { $remaining += $todo }
    }
    $script:todos = $remaining
    Save-Todos
    Rebuild-TodoList
    if ($script:todoShown) {
      $script:todoWindow.UpdateLayout()
      Position-Todo
    }
  }

  function Position-Todo {
    if ($null -eq $script:todoWindow) { return }
    $bounds = Get-VirtualBounds
    $todoWidth = [Math]::Max(160.0, [double]$script:todoWindow.ActualWidth)
    $todoHeight = [Math]::Max(80.0, [double]$script:todoWindow.ActualHeight)
    $left = [double]$script:win.Left + ((190.0 - $todoWidth) / 2.0)
    $top = [double]$script:win.Top - $todoHeight - 10.0
    if ($top -lt ($bounds.Top + 4.0)) {
      $top = [double]$script:win.Top + 310.0 + 10.0
    }
    $left = [Math]::Max($bounds.Left + 4.0, [Math]::Min($left, $bounds.Left + $bounds.Width - $todoWidth - 4.0))
    $top = [Math]::Max($bounds.Top + 4.0, [Math]::Min($top, $bounds.Top + $bounds.Height - $todoHeight - 4.0))
    $script:todoWindow.Left = $left
    $script:todoWindow.Top = $top
  }

  function Hide-Todo {
    if ($null -ne $script:todoWindow -and $script:todoShown) { $script:todoWindow.Hide() }
    $script:todoShown = $false
    Update-MenuLabels
  }

  function Show-Todo {
    if ($null -eq $script:todoWindow) { return }
    Hide-Bubble
    Rebuild-TodoList
    $script:todoWindow.Show()
    $script:todoWindow.UpdateLayout()
    Position-Todo
    $script:todoShown = $true
    Update-MenuLabels
    try { $script:todoWindow.Activate() | Out-Null } catch {}
    $script:todoInput.Focus() | Out-Null
  }

  function Toggle-Todo {
    if ($script:todoShown) { Hide-Todo } else { Show-Todo }
  }

  function Update-MenuLabels {
    if ($null -ne $script:todoMenuLabel) {
      if ($script:todoShown) {
        $script:todoMenuLabel.Text = 'Hide to-do list'
      } else {
        $script:todoMenuLabel.Text = 'Show to-do list'
      }
    }
    if ($null -ne $script:pinMenuLabel) {
      if ($script:pinned) {
        $script:pinMenuLabel.Text = 'Unlock position'
      } else {
        $script:pinMenuLabel.Text = 'Lock position'
      }
    }
  }

  function Toggle-Pin {
    $script:pinned = -not $script:pinned
    Update-MenuLabels
    Save-Position
    Write-Log ('pinned=' + [string]$script:pinned)
  }

  function Hide-PetMenu {
    if ($null -ne $script:menuWindow -and $script:menuShown) { $script:menuWindow.Hide() }
    $script:menuShown = $false
  }

  function Show-PetMenu([double]$offsetX = 110, [double]$offsetY = 140) {
    if ($null -eq $script:menuWindow) { return }
    Update-MenuLabels
    $script:todoMenuRow.Background = [System.Windows.Media.Brushes]::Transparent
    $script:pinMenuRow.Background = [System.Windows.Media.Brushes]::Transparent
    $script:menuShown = $true
    $script:menuWindow.Show()
    $script:menuWindow.UpdateLayout()
    $bounds = Get-VirtualBounds
    $menuWidth = [Math]::Max(180.0, [double]$script:menuWindow.ActualWidth)
    $menuHeight = [Math]::Max(60.0, [double]$script:menuWindow.ActualHeight)
    $left = [double]$script:win.Left + $offsetX
    $top = [double]$script:win.Top + $offsetY
    if ($left + $menuWidth -gt $bounds.Left + $bounds.Width - 4.0) { $left = $bounds.Left + $bounds.Width - $menuWidth - 4.0 }
    if ($top + $menuHeight -gt $bounds.Top + $bounds.Height - 4.0) { $top = $bounds.Top + $bounds.Height - $menuHeight - 4.0 }
    $left = [Math]::Max($bounds.Left + 4.0, $left)
    $top = [Math]::Max($bounds.Top + 4.0, $top)
    $script:menuWindow.Left = $left
    $script:menuWindow.Top = $top
    try { $script:menuWindow.Activate() | Out-Null } catch {}
    try { $script:menuWindow.Focus() | Out-Null } catch {}
  }

  Load-Todos

  # ---- main pet window ----
  $script:win = New-Object System.Windows.Window
  $script:win.WindowStyle = [System.Windows.WindowStyle]::None
  $script:win.AllowsTransparency = $true
  $script:win.Background = [System.Windows.Media.Brushes]::Transparent
  $script:win.Topmost = $true
  $script:win.ShowInTaskbar = $false
  $script:win.ShowActivated = $false
  $script:win.ResizeMode = [System.Windows.ResizeMode]::NoResize
  $script:win.Width = 190
  $script:win.Height = 310
  $script:win.WindowStartupLocation = [System.Windows.WindowStartupLocation]::Manual

  $bitmap = New-Object System.Windows.Media.Imaging.BitmapImage
  $bitmap.BeginInit()
  $bitmap.CacheOption = [System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad
  $bitmap.UriSource = [System.Uri]::new($ImagePath)
  $bitmap.EndInit()
  $bitmap.Freeze()

  $script:grid = New-Object System.Windows.Controls.Grid

  $script:ground = New-Object System.Windows.Shapes.Ellipse
  $script:ground.Width = 92
  $script:ground.Height = 15
  $script:ground.Fill = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#66081830')
  $groundBlur = New-Object System.Windows.Media.Effects.BlurEffect
  $groundBlur.Radius = 8
  $script:ground.Effect = $groundBlur
  $script:ground.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Center
  $script:ground.VerticalAlignment = [System.Windows.VerticalAlignment]::Bottom
  $script:ground.Margin = [System.Windows.Thickness]::new(0, 0, 0, 12)
  $script:ground.IsHitTestVisible = $false
  $script:grid.Children.Add($script:ground) | Out-Null

  $script:floatTransform = New-Object System.Windows.Media.TranslateTransform
  $script:img = New-Object System.Windows.Controls.Image
  $script:img.Source = $bitmap
  $script:img.Stretch = [System.Windows.Media.Stretch]::Uniform
  $script:img.Width = 150
  $script:img.Height = 270
  $script:img.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Center
  $script:img.VerticalAlignment = [System.Windows.VerticalAlignment]::Top
  $script:img.Margin = [System.Windows.Thickness]::new(0, 14, 0, 0)
  $script:img.RenderTransform = $script:floatTransform
  $shadow = New-Object System.Windows.Media.Effects.DropShadowEffect
  $shadow.Color = [System.Windows.Media.Color]::FromArgb(255, 5, 18, 42)
  $shadow.BlurRadius = 18
  $shadow.ShadowDepth = 10
  $shadow.Direction = 270
  $shadow.Opacity = 0.36
  $script:img.Effect = $shadow
  $script:grid.Children.Add($script:img) | Out-Null

  $script:liveDot = New-Object System.Windows.Shapes.Ellipse
  $script:liveDot.Width = 9
  $script:liveDot.Height = 9
  $script:liveDot.Fill = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#FF5FE3A0')
  $script:liveDot.Stroke = [System.Windows.Media.Brushes]::White
  $script:liveDot.StrokeThickness = 2
  $script:liveDot.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Left
  $script:liveDot.VerticalAlignment = [System.Windows.VerticalAlignment]::Bottom
  $script:liveDot.Margin = [System.Windows.Thickness]::new(29, 0, 0, 33)
  $script:liveDot.Visibility = [System.Windows.Visibility]::Collapsed
  $script:liveDot.IsHitTestVisible = $false
  $dotGlow = New-Object System.Windows.Media.Effects.DropShadowEffect
  $dotGlow.Color = [System.Windows.Media.Color]::FromArgb(255, 95, 227, 160)
  $dotGlow.BlurRadius = 8
  $dotGlow.ShadowDepth = 0
  $dotGlow.Opacity = 0.7
  $script:liveDot.Effect = $dotGlow
  $script:grid.Children.Add($script:liveDot) | Out-Null

  $script:win.Content = $script:grid

  $startLeft = [double]::NaN
  $startTop = [double]::NaN
  if (-not [string]::IsNullOrEmpty($script:positionFile) -and (Test-Path -LiteralPath $script:positionFile)) {
    try {
      $saved = Get-Content -LiteralPath $script:positionFile -Raw | ConvertFrom-Json
      if ($null -ne $saved -and $null -ne $saved.left -and $null -ne $saved.top) {
        $startLeft = [double]$saved.left
        $startTop = [double]$saved.top
        if ($null -ne $saved.pinned) { $script:pinned = [bool]$saved.pinned }
      }
    } catch {}
  }
  $virtual = Get-VirtualBounds
  $valid = (-not [double]::IsNaN($startLeft)) -and (-not [double]::IsNaN($startTop)) -and
    ($startLeft -ge ($virtual.Left - 60.0)) -and ($startLeft -le ($virtual.Left + $virtual.Width - 60.0)) -and
    ($startTop -ge ($virtual.Top - 60.0)) -and ($startTop -le ($virtual.Top + $virtual.Height - 60.0))
  if (-not $valid) {
    $workArea = [System.Windows.SystemParameters]::WorkArea
    $startLeft = [double]$workArea.Right - 190.0 - 18.0
    $startTop = [double]$workArea.Bottom - 310.0 - 12.0
  }
  $startLeft = [Math]::Max($virtual.Left, [Math]::Min($startLeft, $virtual.Left + $virtual.Width - 190.0))
  $startTop = [Math]::Max($virtual.Top, [Math]::Min($startTop, $virtual.Top + $virtual.Height - 310.0))
  $script:win.Left = $startLeft
  $script:win.Top = $startTop

  # ---- right-click menu (same card styling as bubble / to-do) ----
  $script:menuWindow = New-Object System.Windows.Window
  $script:menuWindow.WindowStyle = [System.Windows.WindowStyle]::None
  $script:menuWindow.AllowsTransparency = $true
  $script:menuWindow.Background = [System.Windows.Media.Brushes]::Transparent
  $script:menuWindow.Topmost = $true
  $script:menuWindow.ShowInTaskbar = $false
  $script:menuWindow.ShowActivated = $true
  $script:menuWindow.ResizeMode = [System.Windows.ResizeMode]::NoResize
  $script:menuWindow.SizeToContent = [System.Windows.SizeToContent]::WidthAndHeight
  $script:menuWindow.WindowStartupLocation = [System.Windows.WindowStartupLocation]::Manual

  $menuBorder = New-Object System.Windows.Controls.Border
  $menuBorder.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#ED141C2C')
  $menuBorder.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#33FFFFFF')
  $menuBorder.BorderThickness = [System.Windows.Thickness]::new(1)
  $menuBorder.CornerRadius = [System.Windows.CornerRadius]::new(12)
  $menuBorder.Padding = [System.Windows.Thickness]::new(8)
  $menuBorder.MinWidth = 220

  $menuStack = New-Object System.Windows.Controls.StackPanel
  $script:todoMenuRow = New-Object System.Windows.Controls.Border
  $script:todoMenuRow.Background = [System.Windows.Media.Brushes]::Transparent
  $script:todoMenuRow.CornerRadius = [System.Windows.CornerRadius]::new(8)
  $script:todoMenuRow.Padding = [System.Windows.Thickness]::new(10, 7, 10, 7)
  $script:todoMenuRow.Cursor = [System.Windows.Input.Cursors]::Hand
  $script:todoMenuLabel = New-Text 'Show to-do list' 12 $brushWhite
  $script:todoMenuRow.Child = $script:todoMenuLabel
  $script:todoMenuRow.Add_MouseEnter({ param($sender, $event); $sender.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#22FFFFFF') })
  $script:todoMenuRow.Add_MouseLeave({ param($sender, $event); $sender.Background = [System.Windows.Media.Brushes]::Transparent })
  $script:todoMenuRow.Add_MouseLeftButtonUp({
    param($sender, $event)
    $event.Handled = $true
    Hide-PetMenu
    Toggle-Todo
  })
  $menuStack.Children.Add($script:todoMenuRow) | Out-Null

  $script:pinMenuRow = New-Object System.Windows.Controls.Border
  $script:pinMenuRow.Background = [System.Windows.Media.Brushes]::Transparent
  $script:pinMenuRow.CornerRadius = [System.Windows.CornerRadius]::new(8)
  $script:pinMenuRow.Padding = [System.Windows.Thickness]::new(10, 7, 10, 7)
  $script:pinMenuRow.Cursor = [System.Windows.Input.Cursors]::Hand
  $script:pinMenuLabel = New-Text 'Lock position' 12 $brushWhite
  $script:pinMenuRow.Child = $script:pinMenuLabel
  $script:pinMenuRow.Add_MouseEnter({ param($sender, $event); $sender.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#22FFFFFF') })
  $script:pinMenuRow.Add_MouseLeave({ param($sender, $event); $sender.Background = [System.Windows.Media.Brushes]::Transparent })
  $script:pinMenuRow.Add_MouseLeftButtonUp({
    param($sender, $event)
    $event.Handled = $true
    Hide-PetMenu
    Toggle-Pin
  })
  $menuStack.Children.Add($script:pinMenuRow) | Out-Null

  $menuBorder.Child = $menuStack
  $script:menuWindow.Content = $menuBorder
  $script:menuWindow.Add_Deactivated({ Hide-PetMenu })
  $script:menuWindow.Add_KeyDown({
    param($sender, $event)
    if ($event.Key -eq [System.Windows.Input.Key]::Escape) {
      $event.Handled = $true
      Hide-PetMenu
    }
  })
  Update-MenuLabels

  # ---- balance / status bubble ----
  $script:bubble = New-Object System.Windows.Window
  $script:bubble.WindowStyle = [System.Windows.WindowStyle]::None
  $script:bubble.AllowsTransparency = $true
  $script:bubble.Background = [System.Windows.Media.Brushes]::Transparent
  $script:bubble.Topmost = $true
  $script:bubble.ShowInTaskbar = $false
  $script:bubble.ShowActivated = $false
  $script:bubble.ResizeMode = [System.Windows.ResizeMode]::NoResize
  $script:bubble.SizeToContent = [System.Windows.SizeToContent]::WidthAndHeight
  $script:bubble.WindowStartupLocation = [System.Windows.WindowStartupLocation]::Manual

  $border = New-Object System.Windows.Controls.Border
  $border.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#ED141C2C')
  $border.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#33FFFFFF')
  $border.BorderThickness = [System.Windows.Thickness]::new(1)
  $border.CornerRadius = [System.Windows.CornerRadius]::new(12)
  $border.Padding = [System.Windows.Thickness]::new(14, 10, 14, 10)

  $panel = New-Object System.Windows.Controls.StackPanel
  $header = New-Object System.Windows.Controls.StackPanel
  $header.Orientation = [System.Windows.Controls.Orientation]::Horizontal
  $header.Children.Add((New-Text 'Whale Girl' 11 $brushMuted)) | Out-Null
  $spacer = New-Object System.Windows.Controls.Border
  $spacer.Width = 150
  $header.Children.Add($spacer) | Out-Null
  $closeButton = New-Text '×' 14 $brushMuted
  $closeButton.Cursor = [System.Windows.Input.Cursors]::Hand
  $closeButton.Add_MouseLeftButtonUp({ param($s, $e); Hide-Bubble })
  $header.Children.Add($closeButton) | Out-Null
  $panel.Children.Add($header) | Out-Null

  $script:balanceText = New-Text 'Credit —' 20 $brushWhite
  $script:balanceText.FontWeight = [System.Windows.FontWeights]::SemiBold
  $script:balanceText.Margin = [System.Windows.Thickness]::new(0, 6, 0, 0)
  $panel.Children.Add($script:balanceText) | Out-Null

  $script:bonusText = New-Text '' 11 $brushGreen
  $script:bonusText.Visibility = [System.Windows.Visibility]::Collapsed
  $panel.Children.Add($script:bonusText) | Out-Null

  $script:statusText = New-Text '○ Idle' 12 $brushMuted
  $script:statusText.Margin = [System.Windows.Thickness]::new(0, 8, 0, 0)
  $panel.Children.Add($script:statusText) | Out-Null

  $script:updatedText = New-Text '' 10 $brushMuted
  $script:updatedText.Visibility = [System.Windows.Visibility]::Collapsed
  $panel.Children.Add($script:updatedText) | Out-Null

  $border.Child = $panel
  $script:bubble.Content = $border

  # ---- to-do window ----
  $script:todoWindow = New-Object System.Windows.Window
  $script:todoWindow.WindowStyle = [System.Windows.WindowStyle]::None
  $script:todoWindow.AllowsTransparency = $true
  $script:todoWindow.Background = [System.Windows.Media.Brushes]::Transparent
  $script:todoWindow.Topmost = $true
  $script:todoWindow.ShowInTaskbar = $false
  $script:todoWindow.ShowActivated = $true
  $script:todoWindow.ResizeMode = [System.Windows.ResizeMode]::NoResize
  $script:todoWindow.SizeToContent = [System.Windows.SizeToContent]::WidthAndHeight
  $script:todoWindow.WindowStartupLocation = [System.Windows.WindowStartupLocation]::Manual

  $todoBorder = New-Object System.Windows.Controls.Border
  $todoBorder.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#ED141C2C')
  $todoBorder.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#33FFFFFF')
  $todoBorder.BorderThickness = [System.Windows.Thickness]::new(1)
  $todoBorder.CornerRadius = [System.Windows.CornerRadius]::new(12)
  $todoBorder.Padding = [System.Windows.Thickness]::new(14, 10, 14, 12)
  $todoBorder.Width = 280

  $todoStack = New-Object System.Windows.Controls.StackPanel
  $todoHeader = New-Object System.Windows.Controls.StackPanel
  $todoHeader.Orientation = [System.Windows.Controls.Orientation]::Horizontal
  $todoHeader.Children.Add((New-Text 'To-do' 11 $brushMuted)) | Out-Null
  $todoSpacer = New-Object System.Windows.Controls.Border
  $todoSpacer.Width = 190
  $todoHeader.Children.Add($todoSpacer) | Out-Null
  $todoClose = New-Text '×' 14 $brushMuted
  $todoClose.Cursor = [System.Windows.Input.Cursors]::Hand
  $todoClose.Add_MouseLeftButtonUp({ param($sender, $event); Hide-Todo })
  $todoHeader.Children.Add($todoClose) | Out-Null
  $todoStack.Children.Add($todoHeader) | Out-Null

  $todoLabel = New-Text 'New task' 10 $brushMuted
  $todoLabel.Margin = [System.Windows.Thickness]::new(0, 8, 0, 2)
  $todoStack.Children.Add($todoLabel) | Out-Null

  $todoInputRow = New-Object System.Windows.Controls.StackPanel
  $todoInputRow.Orientation = [System.Windows.Controls.Orientation]::Horizontal
  $script:todoInput = New-Object System.Windows.Controls.TextBox
  $script:todoInput.Width = 190
  $script:todoInput.Height = 24
  $script:todoInput.FontSize = 12
  $script:todoInput.FontFamily = $fontFamily
  $script:todoInput.Foreground = [System.Windows.Media.Brushes]::White
  $script:todoInput.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#FF1F2A3B')
  $script:todoInput.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#55FFFFFF')
  $script:todoInput.BorderThickness = [System.Windows.Thickness]::new(1)
  $script:todoInput.Padding = [System.Windows.Thickness]::new(4, 2, 4, 2)
  $script:todoInput.VerticalContentAlignment = [System.Windows.VerticalAlignment]::Center
  $script:todoInput.Add_KeyDown({
    param($sender, $event)
    if ($event.Key -eq [System.Windows.Input.Key]::Return) {
      $event.Handled = $true
      Add-Todo
    }
  })
  $todoInputRow.Children.Add($script:todoInput) | Out-Null

  $todoAddButton = New-Object System.Windows.Controls.Button
  $todoAddButton.Content = 'Add'
  $todoAddButton.Width = 52
  $todoAddButton.Height = 24
  $todoAddButton.Margin = [System.Windows.Thickness]::new(6, 0, 0, 0)
  $todoAddButton.FontSize = 11
  $todoAddButton.FontFamily = $fontFamily
  $todoAddButton.Foreground = [System.Windows.Media.Brushes]::White
  $todoAddButton.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#FF2D6CDF')
  $todoAddButton.BorderThickness = [System.Windows.Thickness]::new(0)
  $todoAddButton.Add_Click({ param($sender, $event); Add-Todo })
  $todoInputRow.Children.Add($todoAddButton) | Out-Null
  $todoStack.Children.Add($todoInputRow) | Out-Null

  $todoScroll = New-Object System.Windows.Controls.ScrollViewer
  $todoScroll.MaxHeight = 260
  $todoScroll.VerticalScrollBarVisibility = [System.Windows.Controls.ScrollBarVisibility]::Auto
  $todoScroll.HorizontalScrollBarVisibility = [System.Windows.Controls.ScrollBarVisibility]::Disabled
  $todoScroll.Margin = [System.Windows.Thickness]::new(0, 8, 0, 0)
  $script:todoItems = New-Object System.Windows.Controls.StackPanel
  $todoScroll.Content = $script:todoItems
  $todoStack.Children.Add($todoScroll) | Out-Null

  $todoBorder.Child = $todoStack
  $script:todoWindow.Content = $todoBorder

  # ---- timers ----
  $script:hideTimer = New-Object System.Windows.Threading.DispatcherTimer
  $script:hideTimer.Interval = [TimeSpan]::FromSeconds(12)
  $script:hideTimer.Add_Tick({ Hide-Bubble })

  $script:pollTimer = New-Object System.Windows.Threading.DispatcherTimer
  $script:pollTimer.Interval = [TimeSpan]::FromSeconds(5)
  $script:pollTimer.Add_Tick({ Update-State })

  $script:parentTimer = New-Object System.Windows.Threading.DispatcherTimer
  $script:parentTimer.Interval = [TimeSpan]::FromSeconds(5)
  $script:parentTimer.Add_Tick({
    if ($script:parentPid -gt 0) {
      $parent = Get-Process -Id $script:parentPid -ErrorAction SilentlyContinue
      if ($null -eq $parent) {
        try { $script:win.Close() } catch {}
      }
    }
  })

  # ---- drag / click ----
  $script:dragLeft = 0.0
  $script:dragTop = 0.0
  $script:img.Add_MouseLeftButtonDown({
    param($sender, $event)
    if ($event.ClickCount -gt 1) { return }
    if ($script:pinned) {
      if ($script:todoShown) { Hide-Todo }
      if ($script:bubbleShown) { Hide-Bubble } else { Show-Bubble }
      return
    }
    $script:dragLeft = $script:win.Left
    $script:dragTop = $script:win.Top
    try { $script:win.DragMove() } catch { return }
    $moved = ([Math]::Abs($script:win.Left - $script:dragLeft) -gt 1.0) -or ([Math]::Abs($script:win.Top - $script:dragTop) -gt 1.0)
    if ($moved) {
      Save-Position
      if ($script:bubbleShown) { Position-Bubble }
      if ($script:todoShown) { Position-Todo }
    } else {
      if ($script:todoShown) { Hide-Todo }
      if ($script:bubbleShown) { Hide-Bubble } else { Show-Bubble }
    }
  })
  $script:win.Add_MouseRightButtonUp({
    param($sender, $event)
    $event.Handled = $true
    if ($script:menuShown) {
      Hide-PetMenu
    } else {
      $point = $event.GetPosition($script:win)
      Show-PetMenu ($point.X + 4.0) ($point.Y + 4.0)
    }
  })

  $script:win.Add_Loaded({
    Write-Log 'loaded'
    Update-State
    $script:pollTimer.Start()
    $script:parentTimer.Start()
    Write-Log 'timers started'
  })

  $script:app = New-Object System.Windows.Application
  $script:app.ShutdownMode = [System.Windows.ShutdownMode]::OnMainWindowClose
  Write-Log 'ready'
  $script:app.Run($script:win) | Out-Null
  Write-Log 'closed'
} catch {
  Write-Log ('ERROR: ' + ($_ | Out-String))
  exit 1
}
