##############################################################
# Version: ALF Lab Builder 2.2.11   (should match VERSION.txt - if this file was replaced on its own, check it is from the same release)
# ALFLabBuilder.ps1   -   1. ALF Lab Builder - Planning Console
# A simple window for keeping track of every value the Azure Local lab needs,
# and "rolling out" the lab scripts with those values filled in.
#
# HOW IT WORKS
#   - LabValues.json holds every value (name, description, example, rules).
#   - The lab scripts contain placeholders like {{HostVMName}}.
#   - "Roll out scripts" copies the scripts to the rollout folder and replaces
#     every {{placeholder}} with its value. The originals are never changed.
#   - Copy the rolled-out scripts to where they run (e.g. C:\ISO on the host).
#
# START IT: double-click Launch-ALFLabBuilder.cmd  (or run this file in Windows PowerShell)
#
# ADD A NEW VALUE: add an entry to LabValues.json, then put {{YourKey}} in the scripts.
#
# SHARING: "Export for sharing" writes a copy of your values with private ones (tenant ID,
#          subscription ID - anything marked "Private") and your folder paths removed.
##############################################################

param(
    [string]$ValuesFile = (Join-Path $PSScriptRoot "LabValues.json")
)

$ALFVersion = "2.2.11"   #increment on EVERY change (also LabValues.example.json, VERSION.txt, CHANGELOG.md)
. (Join-Path $PSScriptRoot 'ALFHostSizing.ps1')
. (Join-Path $PSScriptRoot 'ALFGuestSizing.ps1')
. (Join-Path $PSScriptRoot 'ALFGuestStatus.ps1')   #shared target solution version list
. (Join-Path $PSScriptRoot 'ALFNodeSettings.ps1')  #Azure Local image link check at roll-out
$script:HostSkus = @()
$script:HostSkuContext = ''
$script:SizingMode = 'Starter'   #chosen with the three sizing option buttons; saved in LabValues.json
#Values the fasttrack and starter template buttons apply - only from SizingPresets.json, read again each time a
#plan loads and each time either button is clicked; right-click either button to record the current sizing there.
$SizingPresetsFile = Join-Path $PSScriptRoot 'SizingPresets.json'
$script:SizingPresets = @{}
$script:SizingPresetProblems = @{}

#Section colours: each numbered section belongs to a phase, which sets its header colour
#   Lab     (blue)   - building the lab platform: Azure, the Super Host, the lab network, the lab VMs, the admin station
#   Cluster (purple) - building the Azure Local cluster: cluster, Active Directory, nodes, portal wizard
$SectionPhase = @{ "1" = "Lab"; "2" = "Lab"; "3" = "Lab"; "4" = "Lab"; "5" = "Cluster"; "6" = "Cluster"; "7" = "Cluster"; "8" = "Cluster"; "9" = "Lab" }

#WPF needs a single-threaded (STA) PowerShell - restart in one if needed
if ([Threading.Thread]::CurrentThread.ApartmentState -ne "STA") {
    Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -STA -File `"$PSCommandPath`" -ValuesFile `"$ValuesFile`""
    return
}

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms

#One row in the table. INotifyPropertyChanged makes edits show up everywhere straight away.
if (-not ("LabValue" -as [type])) {
    Add-Type -TypeDefinition @'
using System.ComponentModel;
public class LabValue : INotifyPropertyChanged {
    private string _value;
    private string _status;
    private bool _locked;
    private bool _notApplicable;
    public System.Collections.ObjectModel.ObservableCollection<string> Choices { get; set; }
    public string Key { get; set; }
    public string Group { get; set; }
    public string Label { get; set; }
    public string Description { get; set; }
    public string Example { get; set; }
    public string Pattern { get; set; }
    public string Hint { get; set; }
    public string UsedIn { get; set; }
    public string DifferentFrom { get; set; }
    public string Type { get; set; }
    public string Command { get; set; }
    public string IdentifierTemplate { get; set; }
    public bool Private { get; set; }
    public string Phase { get; set; }
    public string Token { get { return Type == "reminder" ? "(reminder - not used in scripts)" : Type == "info" ? "(built-in - not used in scripts)" : Type == "portal" ? "(Azure portal wizard)" : Type == "command" ? "(double-click to create the file)" : Type == "cli" ? "(Azure CLI - double-click to copy)" : "{{" + Key + "}}"; } }
    public string Value  { get { return _value; }  set { _value = value;  Notify("Value"); Notify("IsOnPremises"); Notify("IsAzureVm"); } }
    public string Status { get { return _status; } set { _status = value; Notify("Status"); } }
    //Locked by the fasttrack sizing option; Editable is its opposite, for XAML bindings.
    public bool Locked   { get { return _locked; } set { _locked = value; Notify("Locked"); Notify("Editable"); Notify("Usable"); } }
    public bool Editable { get { return !_locked; } }
    //An Azure-only Super Host row while the Super Host type is on-premises: greyed out and not edited.
    public bool NotApplicable { get { return _notApplicable; } set { _notApplicable = value; Notify("NotApplicable"); Notify("Usable"); } }
    public bool Usable   { get { return !_locked && !_notApplicable; } }
    //The two Super Host type option buttons (SuperHostType row)
    public bool IsOnPremises { get { return _value == "OnPremises"; } set { if (value) Value = "OnPremises"; } }
    public bool IsAzureVm    { get { return _value != "OnPremises"; } set { if (value) Value = "AzureVM"; } }
    public event PropertyChangedEventHandler PropertyChanged;
    private void Notify(string name) {
        PropertyChangedEventHandler h = PropertyChanged;
        if (h != null) h(this, new PropertyChangedEventArgs(name));
    }
}
'@
}


#========== WINDOW LAYOUT ==========
[xml]$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="1. ALF Lab Builder - Planning Console" Height="1030" Width="1425"
        WindowStartupLocation="CenterScreen" FontFamily="Segoe UI" FontSize="15">
  <Window.Resources>
    <!-- Sizing option buttons. Until one is chosen each shows a slight tint of its own colour (green = Fast Track,
         yellow = starter template, red = Let's get crazy!!). Then the chosen one (Tag=Selected) is a strong shade of it with
         white text and the other two (Tag=Muted) are plain grey.
         The template darkens any colour slightly on hover and press. -->
    <Style x:Key="SizingChoice" TargetType="Button">
      <Setter Property="Width" Value="235"/>
      <Setter Property="Padding" Value="8,4"/>
      <Setter Property="Margin" Value="8,0,0,0"/>
      <Setter Property="Foreground" Value="#1F1F1F"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Grid SnapsToDevicePixels="True">
              <Border Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="3"/>
              <Border Name="shade" Background="Black" Opacity="0" CornerRadius="3"/>
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center" Margin="{TemplateBinding Padding}" RecognizesAccessKey="True"/>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="shade" Property="Opacity" Value="0.07"/></Trigger>
              <Trigger Property="IsPressed" Value="True"><Setter TargetName="shade" Property="Opacity" Value="0.15"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="SizingFastTrack" TargetType="Button" BasedOn="{StaticResource SizingChoice}">
      <Setter Property="Background" Value="#E3F4E1"/>
      <Setter Property="BorderBrush" Value="#8CC48A"/>
      <Style.Triggers>
        <Trigger Property="Tag" Value="Selected">
          <Setter Property="Background" Value="#107C10"/>
          <Setter Property="BorderBrush" Value="#0B5A0B"/>
          <Setter Property="Foreground" Value="White"/>
        </Trigger>
        <Trigger Property="Tag" Value="Muted">
          <Setter Property="Background" Value="#F7F7F7"/>
          <Setter Property="BorderBrush" Value="#CCCCCC"/>
        </Trigger>
      </Style.Triggers>
    </Style>
    <Style x:Key="SizingStarter" TargetType="Button" BasedOn="{StaticResource SizingChoice}">
      <Setter Property="Background" Value="#FFF6D5"/>
      <Setter Property="BorderBrush" Value="#DDBE5C"/>
      <Style.Triggers>
        <Trigger Property="Tag" Value="Selected">
          <Setter Property="Background" Value="#8A6100"/>
          <Setter Property="BorderBrush" Value="#614400"/>
          <Setter Property="Foreground" Value="White"/>
        </Trigger>
        <Trigger Property="Tag" Value="Muted">
          <Setter Property="Background" Value="#F7F7F7"/>
          <Setter Property="BorderBrush" Value="#CCCCCC"/>
        </Trigger>
      </Style.Triggers>
    </Style>
    <Style x:Key="SizingCrazy" TargetType="Button" BasedOn="{StaticResource SizingChoice}">
      <Setter Property="Background" Value="#FDE7E9"/>
      <Setter Property="BorderBrush" Value="#E39AA0"/>
      <Style.Triggers>
        <Trigger Property="Tag" Value="Selected">
          <Setter Property="Background" Value="#A4262C"/>
          <Setter Property="BorderBrush" Value="#751B1F"/>
          <Setter Property="Foreground" Value="White"/>
        </Trigger>
        <Trigger Property="Tag" Value="Muted">
          <Setter Property="Background" Value="#F7F7F7"/>
          <Setter Property="BorderBrush" Value="#CCCCCC"/>
        </Trigger>
      </Style.Triggers>
    </Style>
  </Window.Resources>
  <DockPanel Margin="12">

    <!-- Title -->
    <StackPanel DockPanel.Dock="Top" Margin="0,0,0,8">
      <StackPanel Orientation="Horizontal">
        <TextBlock Name="txtTitle" FontSize="22" FontWeight="SemiBold" Foreground="#0B5394" Text="1. ALF Lab Builder - Planning Console"/>
        <Border Background="#0B5394" CornerRadius="4" Padding="8,2" Margin="12,4,0,4" VerticalAlignment="Center">
          <TextBlock Name="txtVersion" Foreground="White" FontWeight="SemiBold" Text="v"/>
        </Border>
      </StackPanel>
      <TextBlock Name="txtFile" Foreground="Gray"/>
      <Grid Margin="0,10,0,0">
        <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
        <StackPanel Grid.Column="0">
          <WrapPanel>
            <TextBlock Text="Cluster identifier:" VerticalAlignment="Center" FontWeight="SemiBold" Margin="0,0,8,0"/>
            <TextBox Name="txtIdentifier" Width="75" MaxLength="4" FontFamily="Consolas" FontSize="18"
                     ToolTip="Choose exactly four digits. A new identifier regenerates all numbered lab names from their naming templates."/>
            <Button Name="btnApplyIdentifier" Content="Apply identifier" Padding="12,4" Margin="8,0,0,0"
                    FontWeight="SemiBold" ToolTip="Update all eleven numbered lab names and command previews. Save values and roll out scripts afterward."/>
            <TextBlock Name="txtIdentifierStatus" VerticalAlignment="Center" Margin="10,0,0,0"/>
          </WrapPanel>
          <TextBlock Text="Choose four digits, then Apply identifier. Save values and roll out scripts afterward. Existing Azure resources are not renamed."
                     Foreground="Gray" TextWrapping="Wrap" Margin="0,4,0,0"/>
        </StackPanel>
        <!-- Sizing options. They set or unlock the sizing rows in sections 2 and 4. A new plan has none chosen (no Tag: all
             three tinted, the Fast Track values filled in and locked); once one is chosen it is Tag=Selected and the others Muted.
             The fasttrack title and both tooltips are filled in from SizingPresets.json, read when the plan loads and on each click. -->
        <StackPanel Grid.Column="1" Orientation="Horizontal" VerticalAlignment="Center" Margin="12,0,0,0">
          <Button Name="btnModeFasttrack" Style="{StaticResource SizingFastTrack}">
            <StackPanel><TextBlock Name="txtFasttrackTitle" Text="2-Node Azure Local Fast Track" FontWeight="SemiBold" HorizontalAlignment="Center"/><TextBlock Text="no customization" FontSize="13" HorizontalAlignment="Center"/></StackPanel>
          </Button>
          <Button Name="btnModeStarter" Style="{StaticResource SizingStarter}">
            <StackPanel><TextBlock Text="Azure Local starter template" FontWeight="SemiBold" HorizontalAlignment="Center"/><TextBlock Text="guided customization" FontSize="13" HorizontalAlignment="Center"/></StackPanel>
          </Button>
          <Button Name="btnModeCrazy" Style="{StaticResource SizingCrazy}"
                  ToolTip="Unlocks the sizing rows with no lab minimums, recommendations or SKU RAM match - here and in scripts 00, 04dc, 04adm and 10. Guests must still fit the SuperHost RAM and vCPUs, and the real host is still checked before VMs are created.">
            <StackPanel><TextBlock Text="Let's get crazy!!" FontWeight="SemiBold" HorizontalAlignment="Center"/><TextBlock Text="no guardrails" FontSize="13" HorizontalAlignment="Center"/></StackPanel>
          </Button>
        </StackPanel>
      </Grid>
    </StackPanel>

    <!-- Bottom: folders, buttons, log -->
    <Grid DockPanel.Dock="Bottom" Margin="0,10,0,0">
      <Grid.RowDefinitions>
        <RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="170"/>
      </Grid.RowDefinitions>
      <Grid.ColumnDefinitions>
        <ColumnDefinition Width="160"/><ColumnDefinition Width="*"/><ColumnDefinition Width="100"/>
      </Grid.ColumnDefinitions>

      <TextBlock Grid.Row="0" Grid.Column="0" VerticalAlignment="Center" Text="Script templates:"/>
      <TextBox   Grid.Row="0" Grid.Column="1" Name="txtTemplates" Margin="0,2"/>
      <Button    Grid.Row="0" Grid.Column="2" Name="btnBrowseTemplates" Content="Browse..." Margin="6,2,0,2"/>

      <TextBlock Grid.Row="1" Grid.Column="0" VerticalAlignment="Center" Text="Roll out to:"/>
      <TextBox   Grid.Row="1" Grid.Column="1" Name="txtRollout" Margin="0,2"/>
      <Button    Grid.Row="1" Grid.Column="2" Name="btnBrowseRollout" Content="Browse..." Margin="6,2,0,2"/>

      <StackPanel Grid.Row="2" Grid.ColumnSpan="3" Orientation="Horizontal" Margin="0,8,0,8">
        <Button Name="btnSave"    Content="Save values"        Width="140" Margin="0,0,8,0"/>
        <Button Name="btnReload"  Content="Reload"             Width="100"  Margin="0,0,8,0"/>
        <Button Name="btnCheck"   Content="Check values"       Width="140" Margin="0,0,8,0"/>
        <Button Name="btnRollout" Content="Roll out scripts"   Width="165" Margin="0,0,8,0" FontWeight="SemiBold"/>
        <Button Name="btnOpen"    Content="Open rollout folder" Width="175" Margin="0,0,8,0"/>
        <Button Name="btnShare"   Content="Export for sharing"  Width="175"/>
      </StackPanel>

      <StackPanel Grid.Row="3" Grid.ColumnSpan="3" Orientation="Horizontal" Margin="0,0,0,8">
        <TextBlock Text="Azure (opens a PowerShell window):" VerticalAlignment="Center" FontWeight="SemiBold" Foreground="#0B5394" Margin="0,0,10,0"/>
        <Button Name="btnAzRG"     Content="1. Create resource groups" Width="215" Margin="0,0,8,0"/>
        <Button Name="btnAzRoles"  Content="2. Assign roles on RG"     Width="195" Margin="0,0,8,0"/>
        <Button Name="btnAzPolicy" Content="3. Review Azure Policy"    Width="195" Margin="0,0,8,0"/>
        <Button Name="btnAzProviders" Content="4. Register providers" Width="195" Margin="0,0,8,0"
                ToolTip="Registers the Azure resource providers Azure Local needs. Needed once per subscription; already-registered providers are skipped."/>
        <Button Name="btnAzAll"    Content="All 4"                     Width="80"/>
      </StackPanel>

      <TextBox Grid.Row="4" Grid.ColumnSpan="3" Name="txtLog" IsReadOnly="True" FontFamily="Consolas" FontSize="14"
               VerticalScrollBarVisibility="Auto" TextWrapping="Wrap" Background="#F7F7F7"/>
    </Grid>

    <!-- Middle: values table + details -->
    <Grid>
      <Grid.ColumnDefinitions>
        <ColumnDefinition Width="*"/><ColumnDefinition Width="370"/>
      </Grid.ColumnDefinitions>

      <DataGrid Grid.Column="0" Name="grid" AutoGenerateColumns="False" CanUserAddRows="False" CanUserDeleteRows="False"
                CanUserSortColumns="False" HeadersVisibility="Column" SelectionMode="Single" GridLinesVisibility="Horizontal"
                RowHeight="30">
        <!-- Azure-only Super Host rows are greyed out while the Super Host type is on-premises -->
        <DataGrid.RowStyle>
          <Style TargetType="DataGridRow"><Style.Triggers>
            <DataTrigger Binding="{Binding NotApplicable}" Value="True"><Setter Property="Foreground" Value="#A0A0A0"/></DataTrigger>
          </Style.Triggers></Style>
        </DataGrid.RowStyle>
        <DataGrid.GroupStyle>
          <GroupStyle>
            <GroupStyle.HeaderTemplate>
              <DataTemplate>
                <!-- Coloured band per section. The colour comes from the section's phase (set in $SectionPhase):
                     Lab = building the lab platform, Cluster = building the Azure Local cluster -->
                <Border Margin="0,12,0,2" Padding="10,5" CornerRadius="3">
                  <Border.Style>
                    <Style TargetType="Border">
                      <Setter Property="Background" Value="#0B5394"/>
                      <Style.Triggers>
                        <DataTrigger Binding="{Binding Items[0].Phase}" Value="Cluster">
                          <Setter Property="Background" Value="#5C2D91"/>
                        </DataTrigger>
                      </Style.Triggers>
                    </Style>
                  </Border.Style>
                  <DockPanel>
                    <TextBlock DockPanel.Dock="Right" VerticalAlignment="Center" Margin="12,0,0,0" FontSize="13" Foreground="#E6FFFFFF">
                      <TextBlock.Style>
                        <Style TargetType="TextBlock">
                          <Setter Property="Text" Value="Building the lab"/>
                          <Style.Triggers>
                            <DataTrigger Binding="{Binding Items[0].Phase}" Value="Cluster">
                              <Setter Property="Text" Value="Building the cluster"/>
                            </DataTrigger>
                          </Style.Triggers>
                        </Style>
                      </TextBlock.Style>
                    </TextBlock>
                    <TextBlock Text="{Binding Name}" FontSize="19" FontWeight="SemiBold" Foreground="White" TextTrimming="CharacterEllipsis"/>
                  </DockPanel>
                </Border>
              </DataTemplate>
            </GroupStyle.HeaderTemplate>
            <!-- Each section: its header, its rows, and after section 4 the Super Host sizing summary with a stacked bar per
                 resource (RAM, vCPUs). The chart data is Window.Tag, rebuilt by Update-SizingChart on every sizing change. -->
            <GroupStyle.ContainerStyle>
              <Style TargetType="GroupItem">
                <Setter Property="Template">
                  <Setter.Value>
                    <ControlTemplate TargetType="GroupItem">
                      <StackPanel>
                        <ContentPresenter/>
                        <ItemsPresenter/>
                        <ContentControl Focusable="False" Content="{Binding Tag, RelativeSource={RelativeSource AncestorType=Window}}">
                          <ContentControl.Style>
                            <Style TargetType="ContentControl">
                              <Setter Property="Visibility" Value="Collapsed"/>
                              <Style.Triggers>
                                <DataTrigger Binding="{Binding Name}" Value="4. Lab VMs - domain controller, admin station and Azure Local nodes"><Setter Property="Visibility" Value="Visible"/></DataTrigger>
                              </Style.Triggers>
                            </Style>
                          </ContentControl.Style>
                          <ContentControl.ContentTemplate>
                            <DataTemplate>
                              <Border Name="sizingChart" Background="#EAF3FB" CornerRadius="4" Padding="10,6" Margin="0,8,0,2">
                                <StackPanel>
                                  <TextBlock Text="{Binding Text}" Foreground="{Binding Color}" TextWrapping="Wrap"/>
                                  <ItemsControl ItemsSource="{Binding Bars}" Focusable="False" Margin="0,4,0,0">
                                    <ItemsControl.ItemTemplate>
                                      <DataTemplate>
                                        <DockPanel Margin="0,4,0,0">
                                          <TextBlock DockPanel.Dock="Left" Width="80" Text="{Binding Label}" FontWeight="SemiBold" VerticalAlignment="Center"/>
                                          <Grid DockPanel.Dock="Left" Width="{Binding TrackWidth}" Height="20" VerticalAlignment="Center">
                                            <Border Background="#FFFFFF" BorderBrush="#B0B0B0" BorderThickness="1"/>
                                            <ItemsControl ItemsSource="{Binding Segments}" Focusable="False">
                                              <ItemsControl.ItemsPanel><ItemsPanelTemplate><StackPanel Orientation="Horizontal"/></ItemsPanelTemplate></ItemsControl.ItemsPanel>
                                              <ItemsControl.ItemTemplate><DataTemplate><Border Width="{Binding Width}" Height="20" Background="{Binding Color}" ToolTip="{Binding Tip}"/></DataTemplate></ItemsControl.ItemTemplate>
                                            </ItemsControl>
                                            <Canvas>
                                              <Border Canvas.Left="{Binding MarkerX}" Width="{Binding OverWidth}" Height="20" Background="{Binding OverColor}" Visibility="{Binding MarkerVisibility}" ToolTip="{Binding OverTip}"/>
                                              <Border Canvas.Left="{Binding MarkerX}" Canvas.Top="-3" Width="2" Height="26" Background="#202020" Visibility="{Binding MarkerVisibility}"/>
                                            </Canvas>
                                          </Grid>
                                          <TextBlock Text="{Binding Detail}" Margin="10,0,0,0" VerticalAlignment="Center" TextWrapping="Wrap"/>
                                        </DockPanel>
                                      </DataTemplate>
                                    </ItemsControl.ItemTemplate>
                                  </ItemsControl>
                                  <ItemsControl ItemsSource="{Binding Legend}" Focusable="False" Margin="80,6,0,0">
                                    <ItemsControl.ItemsPanel><ItemsPanelTemplate><WrapPanel/></ItemsPanelTemplate></ItemsControl.ItemsPanel>
                                    <ItemsControl.ItemTemplate>
                                      <DataTemplate>
                                        <StackPanel Orientation="Horizontal" Margin="0,0,16,2">
                                          <Border Width="12" Height="12" Background="{Binding Color}" BorderBrush="#B0B0B0" BorderThickness="1" VerticalAlignment="Center"/>
                                          <TextBlock Text="{Binding Text}" FontSize="13" Margin="5,0,0,0" VerticalAlignment="Center"/>
                                        </StackPanel>
                                      </DataTemplate>
                                    </ItemsControl.ItemTemplate>
                                  </ItemsControl>
                                </StackPanel>
                              </Border>
                            </DataTemplate>
                          </ContentControl.ContentTemplate>
                        </ContentControl>
                      </StackPanel>
                    </ControlTemplate>
                  </Setter.Value>
                </Setter>
              </Style>
            </GroupStyle.ContainerStyle>
          </GroupStyle>
        </DataGrid.GroupStyle>
        <DataGrid.Columns>
          <DataGridTextColumn Header="Name"  Binding="{Binding Label, Mode=OneWay}" IsReadOnly="True" Width="290"/>
          <DataGridTemplateColumn Header="Value" Width="*">
            <DataGridTemplateColumn.CellTemplate>
              <DataTemplate>
                <Grid>
                  <TextBlock Text="{Binding Value}" VerticalAlignment="Center">
                    <TextBlock.Style><Style TargetType="TextBlock"><Style.Triggers>
                      <DataTrigger Binding="{Binding Locked}" Value="True"><Setter Property="Foreground" Value="#707070"/></DataTrigger>
                      <DataTrigger Binding="{Binding NotApplicable}" Value="True"><Setter Property="Foreground" Value="#A0A0A0"/></DataTrigger>
                      <DataTrigger Binding="{Binding Key}" Value="SuperHostType"><Setter Property="Visibility" Value="Collapsed"/></DataTrigger>
                      <DataTrigger Binding="{Binding Key}" Value="HostVMSize"><Setter Property="Visibility" Value="Collapsed"/></DataTrigger>
                      <DataTrigger Binding="{Binding Key}" Value="AzureLocalImageRelease"><Setter Property="Visibility" Value="Collapsed"/></DataTrigger>
                      <DataTrigger Binding="{Binding Key}" Value="NodeCount"><Setter Property="Visibility" Value="Collapsed"/></DataTrigger>
                      <DataTrigger Binding="{Binding Key}" Value="TargetSolutionVersion"><Setter Property="Visibility" Value="Collapsed"/></DataTrigger>
                    </Style.Triggers></Style></TextBlock.Style>
                  </TextBlock>
                  <ComboBox Name="cmbNodeCount" ItemsSource="{Binding Choices}" Text="{Binding Value, UpdateSourceTrigger=PropertyChanged}" IsEditable="True" IsTextSearchEnabled="True" IsEnabled="{Binding Editable}"
                            ToolTip="Number of Azure Local nodes (2-16). Node RAM and vCPUs are budgeted once per node on the SuperHost.">
                    <ComboBox.Style><Style TargetType="ComboBox"><Setter Property="Visibility" Value="Collapsed"/><Style.Triggers>
                      <DataTrigger Binding="{Binding Key}" Value="NodeCount"><Setter Property="Visibility" Value="Visible"/></DataTrigger>
                    </Style.Triggers></Style></ComboBox.Style>
                  </ComboBox>
                  <ComboBox Name="cmbImageRelease" ItemsSource="{Binding Choices}" Text="{Binding Value, UpdateSourceTrigger=PropertyChanged}" IsEditable="True" IsTextSearchEnabled="True"
                            ToolTip="Azure Local release to download and install the nodes from (YYMM). Pick from the list or type a newer one.">
                    <ComboBox.Style><Style TargetType="ComboBox"><Setter Property="Visibility" Value="Collapsed"/><Style.Triggers>
                      <DataTrigger Binding="{Binding Key}" Value="AzureLocalImageRelease"><Setter Property="Visibility" Value="Visible"/></DataTrigger>
                    </Style.Triggers></Style></ComboBox.Style>
                  </ComboBox>
                  <ComboBox Name="cmbTargetVersion" ItemsSource="{Binding Choices}" Text="{Binding Value, UpdateSourceTrigger=PropertyChanged}" IsEditable="True" IsTextSearchEnabled="True"
                            ToolTip="Supported Azure Local versions (Major.YYMM.Build.Revision), newest first. Blank = pick from a list on each node. Pick from the list or type a newer one copied from Microsoft Learn 'Azure Local release information'.">
                    <ComboBox.Style><Style TargetType="ComboBox"><Setter Property="Visibility" Value="Collapsed"/><Style.Triggers>
                      <DataTrigger Binding="{Binding Key}" Value="TargetSolutionVersion"><Setter Property="Visibility" Value="Visible"/></DataTrigger>
                    </Style.Triggers></Style></ComboBox.Style>
                    <ComboBox.ItemTemplate><DataTemplate><TextBlock><TextBlock.Style><Style TargetType="TextBlock"><Setter Property="Text" Value="{Binding}"/><Style.Triggers>
                      <DataTrigger Binding="{Binding}" Value=""><Setter Property="Text" Value="(blank - pick on each node)"/><Setter Property="FontStyle" Value="Italic"/></DataTrigger>
                    </Style.Triggers></Style></TextBlock.Style></TextBlock></DataTemplate></ComboBox.ItemTemplate>
                  </ComboBox>
                  <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                    <StackPanel.Style><Style TargetType="StackPanel"><Setter Property="Visibility" Value="Collapsed"/><Style.Triggers>
                      <DataTrigger Binding="{Binding Key}" Value="SuperHostType"><Setter Property="Visibility" Value="Visible"/></DataTrigger>
                    </Style.Triggers></Style></StackPanel.Style>
                    <RadioButton Name="rbHostOnPremises" Content="On-premises Windows Server with Hyper-V" IsChecked="{Binding IsOnPremises, Mode=TwoWay}" VerticalContentAlignment="Center" Margin="0,0,18,0"
                                 ToolTip="An existing server: enter its vCPUs and RAM for this lab. The Azure-only rows are greyed out and script 00 is skipped."/>
                    <RadioButton Name="rbHostAzureVm" Content="Azure VM" IsChecked="{Binding IsAzureVm, Mode=TwoWay}" VerticalContentAlignment="Center"
                                 ToolTip="Created in Azure by script 00 or the Azure CLI rows, with the Host VM size (SKU) below."/>
                  </StackPanel>
                  <DockPanel IsEnabled="{Binding Usable}">
                    <DockPanel.Style><Style TargetType="DockPanel"><Setter Property="Visibility" Value="Collapsed"/><Style.Triggers>
                      <DataTrigger Binding="{Binding Key}" Value="HostVMSize"><Setter Property="Visibility" Value="Visible"/></DataTrigger>
                    </Style.Triggers></Style></DockPanel.Style>
                    <Button DockPanel.Dock="Right" Name="btnHostSizes" Content="Refresh Azure sizes" Padding="5,0" ToolTip="Requires Azure CLI sign-in. Reads the lab-compatible sizes this subscription can use in the plan's Region (section 5), where the host VM is created."/>
                    <ComboBox Name="cmbHostSize" ItemsSource="{Binding Choices}" Text="{Binding Value, UpdateSourceTrigger=PropertyChanged}" IsEditable="True" IsTextSearchEnabled="True"/>
                  </DockPanel>
                </Grid>
              </DataTemplate>
            </DataGridTemplateColumn.CellTemplate>
            <DataGridTemplateColumn.CellEditingTemplate>
              <DataTemplate><TextBox Text="{Binding Value, UpdateSourceTrigger=PropertyChanged}"/></DataTemplate>
            </DataGridTemplateColumn.CellEditingTemplate>
          </DataGridTemplateColumn>
          <DataGridTextColumn Header="Status" Binding="{Binding Status, Mode=OneWay}" IsReadOnly="True" Width="130"/>
          <DataGridTextColumn Header="Placeholder in scripts" Binding="{Binding Token, Mode=OneWay}" IsReadOnly="True" Width="230"/>
        </DataGrid.Columns>
      </DataGrid>

      <Border Grid.Column="1" Margin="10,0,0,0" Padding="10" BorderBrush="#DDDDDD" BorderThickness="1" Background="#FBFBFB">
        <ScrollViewer VerticalScrollBarVisibility="Auto">
          <StackPanel>
            <TextBlock Name="dLabel" FontSize="17" FontWeight="SemiBold" TextWrapping="Wrap" Text="Select a value"/>
            <TextBlock Name="dDescription" TextWrapping="Wrap" Margin="0,8,0,0"/>
            <TextBlock Text="Example" FontWeight="SemiBold" Margin="0,12,0,0"/>
            <TextBlock Name="dExample" TextWrapping="Wrap" FontFamily="Consolas"/>
            <TextBlock Text="Rules" FontWeight="SemiBold" Margin="0,12,0,0"/>
            <TextBlock Name="dHint" TextWrapping="Wrap"/>
            <TextBlock Text="Used in" FontWeight="SemiBold" Margin="0,12,0,0"/>
            <TextBlock Name="dUsedIn" TextWrapping="Wrap" FontFamily="Consolas"/>
            <TextBlock Text="Placeholder" FontWeight="SemiBold" Margin="0,12,0,0"/>
            <TextBlock Name="dToken" TextWrapping="Wrap" FontFamily="Consolas"/>
          </StackPanel>
        </ScrollViewer>
      </Border>
    </Grid>

  </DockPanel>
</Window>
'@

$window = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
$ui = @{}
$xaml.SelectNodes("//*[@Name]") | ForEach-Object { $ui[$_.Name] = $window.FindName($_.Name) }


#========== DATA ==========
$items = New-Object System.Collections.ObjectModel.ObservableCollection[LabValue]
$ui.grid.ItemsSource = $items
$view = [System.Windows.Data.CollectionViewSource]::GetDefaultView($items)
$view.GroupDescriptions.Add((New-Object System.Windows.Data.PropertyGroupDescription "Group"))

$script:LabData  = $null
$script:Snapshot = ""
$script:AppliedIdentifier = ""
$IdentifierTemplates = [ordered]@{
    HostResourceGroup = 'LABHOST{ClusterIdentifier}-rg'
    HostVMName = 'LABHOST{ClusterIdentifier}-vm'
    ClusterResourceGroup = 'LABCLUSTER{ClusterIdentifier}-rg'
    ClusterName = 'LABcluster{ClusterIdentifier}'
    OUPath = 'OU=LABcluster{ClusterIdentifier},DC=contosolab,DC=local'
    LCMAccountName = 'LCMaccount{ClusterIdentifier}'
    NodeName1 = 'AzL{ClusterIdentifier}Node1'
    NodeName2 = 'AzL{ClusterIdentifier}Node2'
    KeyVaultName = 'LABcluster{ClusterIdentifier}-hcikv'
    CustomLocationName = 'LABcluster{ClusterIdentifier}-cl'
    WitnessStorageAccount = 'labcluster{ClusterIdentifier}sa'
}

function Get-BundledClusterIdentifier([string]$Version) {
    $v = [version]$Version
    $identifier = '{0}{1}{2:D2}' -f $v.Major, $v.Minor, $v.Build
    if ($identifier -cnotmatch '\A[0-9]{4}\z') { throw "Version $Version cannot form a four-digit cluster identifier." }
    return $identifier
}

function Get-ClusterNamingTemplate($Row, [string]$PreviousIdentifier) {
    if ($PreviousIdentifier -cmatch '\A[0-9]{4}\z') {
        $pattern = '(?<![0-9])' + [regex]::Escape($PreviousIdentifier) + '(?![0-9])'
        if ($Row.Value -match $pattern) {
            return ([regex]::new($pattern)).Replace($Row.Value, '{ClusterIdentifier}', 1)
        }
    }
    if ($Row.Key -eq 'OUPath' -and $Row.Value -match '^OU=[^,]+,(.+)$') {
        return 'OU=LABcluster{ClusterIdentifier},' + $Matches[1]
    }
    if ($Row.IdentifierTemplate) { return $Row.IdentifierTemplate }
    return $IdentifierTemplates[$Row.Key]
}

function Get-ClusterIdentifierValues($Rows, [string]$Identifier) {
    if ($Identifier -cnotmatch '\A[0-9]{4}\z') { throw 'The cluster identifier must be exactly four ASCII digits.' }
    $values = [ordered]@{}
    foreach ($row in $Rows) {
        if ($IdentifierTemplates.Contains($row.Key)) {
            $template = if ($row.IdentifierTemplate) { $row.IdentifierTemplate } else { $IdentifierTemplates[$row.Key] }
            if (-not $template.Contains('{ClusterIdentifier}')) { throw "The naming template for $($row.Key) has no cluster identifier." }
            $values[$row.Key] = $template.Replace('{ClusterIdentifier}', $Identifier)
        }
    }
    return $values
}

function Set-ClusterIdentifier([switch]$Quiet, [switch]$Apply) {
    $identifier = $ui.txtIdentifier.Text
    $valid = $identifier -cmatch '\A[0-9]{4}\z'
    $ui.btnApplyIdentifier.IsEnabled = $valid -and $identifier -ne $script:AppliedIdentifier
    if (-not $valid) {
        $ui.txtIdentifierStatus.Text = 'Enter exactly four digits (0000-9999).'
        $ui.txtIdentifierStatus.Foreground = [Windows.Media.Brushes]::DarkRed
        if (-not $Quiet) { Write-Log 'Choose a valid four-digit cluster identifier before saving or generating commands.' }
        return $false
    }
    if ($identifier -ne $script:AppliedIdentifier -and -not $Apply) {
        $ui.txtIdentifierStatus.Text = "Not applied: $identifier. Click Apply identifier (current plan: $script:AppliedIdentifier)."
        $ui.txtIdentifierStatus.Foreground = [Windows.Media.Brushes]::DarkOrange
        if (-not $Quiet) { Write-Log 'Click Apply identifier before saving or generating commands for the new identifier.' }
        return $false
    }
    if ($identifier -eq $script:AppliedIdentifier) {
        $ui.txtIdentifierStatus.Text = "Applied: $identifier (bundle default: $(Get-BundledClusterIdentifier $ALFVersion))"
        $ui.txtIdentifierStatus.Foreground = [Windows.Media.Brushes]::DarkGreen
        return $true
    }
    if (-not $ui.grid.CommitEdit([System.Windows.Controls.DataGridEditingUnit]::Row, $true)) { return $false }
    foreach ($i in $items) {
        if ($IdentifierTemplates.Contains($i.Key)) {
            $i.IdentifierTemplate = Get-ClusterNamingTemplate $i $script:AppliedIdentifier
        }
    }
    try { $values = Get-ClusterIdentifierValues $items $identifier }
    catch { Write-Log $_.Exception.Message; return $false }
    foreach ($i in $items) {
        if ($values.Contains($i.Key)) { $i.Value = $values[$i.Key]; $i.Example = $i.Value }
    }
    $script:AppliedIdentifier = $identifier
    Set-ClusterIdentifier -Quiet | Out-Null
    Update-Commands
    Update-Details
    Write-Log "Cluster identifier $identifier applied to $($values.Count) numbered lab names. Save the plan and roll out scripts for this cluster. Existing Azure resources are not renamed."
    return $true
}

function Write-Log([string]$Text) {
    $ui.txtLog.AppendText("[$(Get-Date -Format 'HH:mm:ss')] $Text`r`n")
    $ui.txtLog.ScrollToEnd()
}

function Get-CurrentJson {
    #Build the JSON from what's on screen
    $values = foreach ($i in $items) {
        [ordered]@{
            Key = $i.Key; Group = $i.Group; Label = $i.Label; Value = $i.Value
            Description = $i.Description; Example = $i.Example
            Pattern = $i.Pattern; Hint = $i.Hint; UsedIn = $i.UsedIn; DifferentFrom = $i.DifferentFrom; Type = $i.Type; Command = $i.Command; Private = $i.Private; IdentifierTemplate = $i.IdentifierTemplate
        }
    }
    $doc = [ordered]@{
        LabName  = $script:LabData.LabName
        Version = $ALFVersion
        ClusterIdentifier = $ui.txtIdentifier.Text
        SizingMode = [string]$script:SizingMode
        Settings = [ordered]@{ TemplateFolder = $ui.txtTemplates.Text; RolloutFolder = $ui.txtRollout.Text }
        Values   = @($values)
    }
    $doc | ConvertTo-Json -Depth 6
}

function Get-ALFDomainNetbiosRow([string]$DomainFqdn) {
    $netbios = $DomainFqdn.Split('.')[0].ToUpperInvariant()
    if ($netbios.Length -gt 15) { $netbios = $netbios.Substring(0, 15) }
    [pscustomobject]@{
        Key = 'DomainNetbios'; Group = '6. Active Directory'; Label = 'Domain NetBIOS name'; Value = $netbios
        Description = 'The short (NetBIOS) name of the lab domain, used for sign-ins like CONTOSOLAB\Administrator. 07dc.DC-CreateForest.ps1 creates the domain with this name and the domain name in section 8 (Management - Domain). Usually the first part of the domain name in capitals. Choose it before 07dc runs - it cannot be changed afterwards.'
        Example = 'CONTOSOLAB'; Pattern = '^(?=.*[A-Za-z])[A-Za-z0-9-]{1,15}$'
        Hint = '1-15 letters, numbers or hyphens, with at least one letter, e.g. CONTOSOLAB'
        UsedIn = '07dc.DC-CreateForest.ps1, 08dc.DC-PostConfig.ps1, 08adm.Admin-Configure.ps1, 09dc.DC-PrepareADForAzureLocal.ps1, 12.Node-Configure.ps1'
        DifferentFrom = ''; Type = ''; Command = ''; Private = $false
    }
}

function Initialize-ALFDomainPlan($Plan) {
    #Plans from 2.0.21 and older have no NetBIOS row - add it at the top of the Active Directory section, taken from the domain name
    $domain = $Plan.Values | Where-Object Key -eq 'DomainFqdn' | Select-Object -First 1
    if (-not $domain) { return }
    if ($domain.Description -match 'typed in') {
        $domain.Description = 'Management tab. The Active Directory domain the nodes join. 07dc.DC-CreateForest.ps1 creates it, and the other lab scripts use it. Choose it before 07dc runs - the OU path in section 6 must end with this domain.'
        $domain.UsedIn = 'Azure portal deployment wizard, 07dc.DC-CreateForest.ps1, 08dc.DC-PostConfig.ps1, 08adm.Admin-Configure.ps1, 12.Node-Configure.ps1'
    }
    if ($Plan.Values | Where-Object Key -eq 'DomainNetbios') { return }
    $netbiosRow = Get-ALFDomainNetbiosRow ([string]$domain.Value)
    $rows = @()
    $added = $false
    foreach ($row in $Plan.Values) {
        if (-not $added -and $row.Key -eq 'OUPath') { $rows += $netbiosRow; $added = $true }
        $rows += $row
    }
    if (-not $added) { $rows += $netbiosRow }
    $Plan.Values = $rows
}

function Get-ALFImagePlanRows {
    [pscustomobject]@{
        Key = 'AzureLocalImageRelease'; Group = '5. Azure Local cluster'; Label = 'Azure Local image release'; Value = '2608'
        Description = 'Which Azure Local release image (ISO) the host downloads and installs the nodes from, as YYMM: 2608 = August 2026. The host downloads https://aka.ms/hcireleaseimage/<release> to C:\ISO and keeps Microsoft''s file name; an ISO already in C:\ISO for the same release is used as is. Before downloading, the host checks that the link leads to that release''s ISO and stops if it doesn''t (Microsoft hasn''t published that release''s image yet); Roll out scripts checks it too. Choose it before Prepare data disk (01) and Create node VMs (10). To move an existing lab to a newer version without a different ISO, set Target solution version below instead.'
        Example = '2608'; Pattern = '^2[6-9](0[1-9]|1[0-2])$'
        Hint = 'Pick 2601 to 2611 from the list (YYMM). Roll out scripts says whether Microsoft has published that release''s ISO; if not, choose an earlier release.'
        UsedIn = '01.Host-PrepareDataDisk.ps1, 10.Host-CreateNodeVMs.ps1, ALFHostConsole.ps1'
        DifferentFrom = ''; Type = ''; Command = ''; Private = $false
    }
    [pscustomobject]@{
        Key = 'TargetSolutionVersion'; Group = '5. Azure Local cluster'; Label = 'Target solution version (optional)'; Value = ''
        Description = 'OPTIONAL. The Azure Local solution version the nodes are brought to when they register with Azure Arc (script 14), so you can plan to roll forward to a newer release without downloading a different ISO. Pick a supported version from the drop-down list (newest first) or type one.         Format Major.YYMM.Build.Revision: in 12.2610.1004.59, 12 is the major line (OS 26100 / 24H2), 2610 is the October 2026 release train, 1004 is the build family and 59 is the revision. When Microsoft re-releases a build with a higher revision, Arc registration rejects the older one (Given TargetSolutionVersion ... is not valid), so always use the newest revision. For a release newer than the list, copy the full version from the Microsoft Learn page Azure Local release information - do not guess the build or revision. Leave it blank to pick from a list on each node when script 14 runs. The Node Console box Target version (next Arc run) overrides it on one node.'
                Example = '12.2610.1004.59'; Pattern = '^[0-9]+(\.[0-9]+){3}$'
                Hint = 'Pick from the list (blank = pick on the node), or type four numbers like 12.2610.1004.59 (Major.YYMM.Build.Revision). Replaced revisions are rejected by Arc.'
        UsedIn = '14.Node-ArcRegister.ps1'
        DifferentFrom = ''; Type = 'optional'; Command = ''; Private = $false
    }
}

function Initialize-ALFImagePlan($Plan) {
    #Plans from 2.1.0 still describe the ISO as renamed to AzureLocal-<release>.iso, and plans before 2.2.10
    #say that name is used when Microsoft's can't be read - refresh that help text
    $release = @($Plan.Values | Where-Object Key -eq 'AzureLocalImageRelease') | Select-Object -First 1
    if ($release -and ([string]$release.Description -like '*\AzureLocal-<release>.iso; an ISO*' -or [string]$release.Description -like '*(AzureLocal-<release>.iso if the name can''t be read)*')) {
        $current = Get-ALFImagePlanRows | Where-Object Key -eq 'AzureLocalImageRelease'
        $release.Description = $current.Description
        if ($release.PSObject.Properties['Hint']) { $release.Hint = $current.Hint }
    }
    #Plans saved before 2.2.07 cite unsupported or replaced example versions - refresh that help text
    $target = @($Plan.Values | Where-Object Key -eq 'TargetSolutionVersion') | Select-Object -First 1
    if ($target -and ([string]$target.Description -like '*Other published examples: 12.2604.1003.1006*' -or [string]$target.Description -like '*in 12.2610.1004.50, 12 is the major line*' -or [string]$target.Description -like '*in 12.2610.1004.57, 12 is the major line*')) {
        $current = Get-ALFImagePlanRows | Where-Object Key -eq 'TargetSolutionVersion'
        $target.Description = $current.Description
        $target.Hint = $current.Hint
        if ($target.PSObject.Properties['Example']) { $target.Example = $current.Example }
    }
    #Plans from 2.0.23 and older have no image-release or target-version rows - add them after the cluster name
    $missing = @(Get-ALFImagePlanRows | Where-Object { $key = $_.Key; -not ($Plan.Values | Where-Object Key -eq $key) })
    if (-not $missing.Count) { return }
    $rows = @()
    $added = $false
    foreach ($row in $Plan.Values) {
        $rows += $row
        if (-not $added -and $row.Key -eq 'ClusterName') { $rows += $missing; $added = $true }
    }
    if (-not $added) { $rows += $missing }
    $Plan.Values = $rows
}

#The Planning Console sections, in order.
function Get-ALFPlanSections {
    @(
        '1. Getting started - Azure tenant and subscription'
        '2. Super Host - Azure VM or on-premises Hyper-V host. This will host the VMs used in this lab'
        '3. Lab network'
        '4. Lab VMs - domain controller, admin station and Azure Local nodes'
        '5. Azure Local cluster'
        '6. Active Directory'
        '7. Nodes'
        '8. Azure portal deployment wizard'
        '9. Admin station'
    )
}

#Plans saved before 2.2.00 keep the guest VM sizing in section 2 ("Azure host VM - super-host ...") and number
#the cluster sections 4-8. Move the guest rows to section 4 and renumber the later sections 5-9, keeping the
#order inside each section. A row in a section this version doesn't know stays after the row it followed.
function Initialize-ALFPlanSections($Plan) {
    $sections = Get-ALFPlanSections
    $guestKeys = @('DCVcpus', 'DCMemoryGB', 'AdminVcpus', 'AdminMemoryGB', 'NodeCount', 'NodeVcpus', 'NodeMemoryGB')
    $titles = [ordered]@{ 'Getting started' = 1; 'Azure host VM' = 2; 'Super Host' = 2; 'Lab network' = 3; 'Lab VMs' = 4
        'Azure Local cluster' = 5; 'Active Directory' = 6; 'Nodes' = 7; 'Azure portal deployment wizard' = 8; 'Admin station' = 9 }
    #Help text that names a section by its old number
    $renumbered = @(
        @{ Key = 'CliCreateHostRG'; Old = 'Built from the values in groups 1, 2 and 4,'; New = 'Built from the values in groups 1, 2 and 5,' }
        @{ Key = 'CliCreateHostVM'; Old = "Region is the plan's Region (section 4)"; New = "Region is the plan's Region (section 5)" }
        @{ Key = 'CliCreateClusterRG'; Old = 'Built from the values in groups 1 and 4,'; New = 'Built from the values in groups 1 and 5,' }
        @{ Key = 'DomainNetbios'; Old = 'the domain name in section 7 (Management - Domain)'; New = 'the domain name in section 8 (Management - Domain)' }
        @{ Key = 'DomainFqdn'; Old = 'the OU path in section 5 must end'; New = 'the OU path in section 6 must end' }
        @{ Key = 'NodeIPEnd'; Old = '(Number of Azure Local nodes in section 2,'; New = '(Number of Azure Local nodes in section 4,' }
    )
    $previous = 0
    $index = 0
    $placed = foreach ($row in @($Plan.Values)) {
        $index++
        $title = ([string]$row.Group) -replace '^\s*\d+\.\s*', ''
        $section = 0
        if ($row.Key -in $guestKeys) { $section = 4 }
        else {
            foreach ($name in $titles.Keys) { if ($title -ceq $name -or $title.StartsWith("$name ")) { $section = $titles[$name]; break } }
        }
        if ($section) {
            if ($row.PSObject.Properties['Group']) { $row.Group = $sections[$section - 1] }
            else { $row | Add-Member -NotePropertyName Group -NotePropertyValue $sections[$section - 1] }
            $previous = $section
        }
        foreach ($change in $renumbered) {
            if ($row.Key -eq $change.Key -and $row.PSObject.Properties['Description'] -and ([string]$row.Description).Contains($change.Old)) {
                $row.Description = ([string]$row.Description).Replace($change.Old, $change.New)
            }
        }
        [pscustomobject]@{ Row = $row; Section = $previous; Index = $index }
    }
    $Plan.Values = @($placed | Sort-Object Section, Index | ForEach-Object { $_.Row })
}

function Get-ALFImageReleaseChoices([string]$Selected) {
    $choices = @(2601..2611 | ForEach-Object { [string]$_ })
    if ($Selected -and $Selected -notin $choices) { $choices += $Selected }
    return $choices
}

function Get-ALFDomainDN([string]$DomainFqdn) {
    return (($DomainFqdn.Split('.') | ForEach-Object { "DC=$_" }) -join ',')
}

#Scripts, command files and host/guest console launchers are rolled out; the Planning Console itself is not
function Get-ALFRolloutTemplateFiles([string]$Folder) {
    return @(Get-ChildItem -LiteralPath $Folder -File | Where-Object {
        ($_.Extension -in ".ps1", ".txt" -and $_.Name -ne "ALFLabBuilder.ps1") -or $_.Name -in @("Launch-ALFHostConsole.cmd", "Launch-ALFDCConsole.cmd", "Launch-ALFAdminConsole.cmd", "Launch-ALFNodeConsole.cmd")
    } | Sort-Object Name)
}

#Every lab file carries a version stamp in its header; '' means the file has none
function Get-ALFTemplateVersion([string]$Text) {
    if ($Text -match '(?m)^(#|rem) Version: ALF Lab Builder (\S+)') { return $Matches[2] }
    return ''
}

#Template files stamped with a different release than this Planning Console
function Get-ALFStaleTemplateFiles([string]$Folder, [string]$Version) {
    $stale = @()
    if (-not $Folder -or -not (Test-Path -LiteralPath $Folder -PathType Container)) { return $stale }
    foreach ($f in Get-ALFRolloutTemplateFiles $Folder) {
        $stamp = Get-ALFTemplateVersion (Get-Content -LiteralPath $f.FullName -Raw)
        if ($stamp -and $stamp -ne $Version) { $stale += [pscustomobject]@{ Name = $f.Name; Version = $stamp } }
    }
    return $stale
}

function Get-ALFFullFolderPath([string]$Folder) {
    try { return [IO.Path]::GetFullPath($Folder).TrimEnd('\') } catch { return $Folder.TrimEnd('\') }
}

#Folders saved in LabValues.json. A saved template folder holding another release's lab files (for example an
#older copy of the Lab Builder) is replaced by this Planning Console's folder, so rollout uses this release's scripts.
function Resolve-ALFRolloutFolders([string]$TemplateFolder, [string]$RolloutFolder, [string]$BuilderFolder, [string]$Version) {
    $result = [pscustomobject]@{
        TemplateFolder = if ($TemplateFolder) { $TemplateFolder } else { $BuilderFolder }
        RolloutFolder  = if ($RolloutFolder) { $RolloutFolder } else { Join-Path $BuilderFolder "Rollout" }
        Note           = ''
    }
    if (-not $TemplateFolder -or (Get-ALFFullFolderPath $TemplateFolder) -eq (Get-ALFFullFolderPath $BuilderFolder)) { return $result }
    $stale = @(Get-ALFStaleTemplateFiles $TemplateFolder $Version)
    if (-not $stale.Count) { return $result }
    $result.TemplateFolder = $BuilderFolder
    #A rollout folder beside the old template folder is that copy's default - move it beside this one too
    if (-not $RolloutFolder -or (Get-ALFFullFolderPath $RolloutFolder) -eq (Get-ALFFullFolderPath (Join-Path $TemplateFolder "Rollout"))) {
        $result.RolloutFolder = Join-Path $BuilderFolder "Rollout"
    }
    $result.Note = "Note: the saved template folder $TemplateFolder has version $((@($stale.Version) | Sort-Object -Unique) -join ', ') scripts; this Planning Console is version $Version. " +
        "Using this Planning Console's folder instead: $BuilderFolder (rollout folder: $($result.RolloutFolder)). Save or roll out to keep these folders."
    return $result
}

function Load-Values {
    if (-not (Test-Path $ValuesFile)) {
        [System.Windows.MessageBox]::Show("Can't find $ValuesFile", "1. ALF Lab Builder - Planning Console") | Out-Null
        return
    }
    $script:LabData = Get-Content $ValuesFile -Raw | ConvertFrom-Json
    Initialize-ALFHostSizingPlan $script:LabData
    Initialize-ALFGuestSizingPlan $script:LabData
    Initialize-ALFNodeCountPlan $script:LabData
    Initialize-ALFDomainPlan $script:LabData
    Initialize-ALFImagePlan $script:LabData
    Initialize-ALFPlanSections $script:LabData
    Initialize-ALFSuperHostPlan $script:LabData
    $identifier = [string]$script:LabData.ClusterIdentifier
    if (-not $identifier) {
        $cluster = $script:LabData.Values | Where-Object Key -eq 'ClusterName' | Select-Object -First 1
        $identifier = if ($cluster.Value -match '(?<![0-9])([0-9]{4})$') { $Matches[1] } else { Get-BundledClusterIdentifier $ALFVersion }
    }
    $items.Clear()
    foreach ($v in @($script:LabData.Values)) {
        $o = New-Object LabValue
        $o.Key = $v.Key; $o.Group = $v.Group; $o.Label = $v.Label; $o.Value = $v.Value
        $o.Description = $v.Description; $o.Example = $v.Example
        $o.Pattern = $v.Pattern; $o.Hint = $v.Hint; $o.UsedIn = $v.UsedIn; $o.DifferentFrom = $v.DifferentFrom; $o.Type = $v.Type; $o.Command = $v.Command; $o.Private = [bool]$v.Private
        $o.Choices = New-Object 'System.Collections.ObjectModel.ObservableCollection[string]'
        if ($o.Key -eq 'HostVMSize') {
            foreach ($choice in Get-ALFHostSizeChoices $o.Value) { $o.Choices.Add($choice) }
        }
        elseif ($o.Key -eq 'AzureLocalImageRelease') {
            foreach ($choice in Get-ALFImageReleaseChoices $o.Value) { $o.Choices.Add($choice) }
        }
        elseif ($o.Key -eq 'NodeCount') {
            foreach ($choice in 2..16) { $o.Choices.Add([string]$choice) }
        }
        elseif ($o.Key -eq 'TargetSolutionVersion') {
            foreach ($choice in Get-ALFTargetSolutionVersionChoices $o.Value) { $o.Choices.Add($choice) }
        }
        $o.IdentifierTemplate = $v.IdentifierTemplate
        if (-not $o.IdentifierTemplate -and $IdentifierTemplates.Contains($o.Key)) {
            #Older plans have no naming templates: retain their prefixes, suffixes and OU parent path.
            $o.IdentifierTemplate = Get-ClusterNamingTemplate $o $identifier
        }
        if ($IdentifierTemplates.Contains($o.Key)) { $o.Example = $o.Value }
        $o.Phase = "Lab"
        if ("$($v.Group)" -match '^(\d+)\.' -and $SectionPhase.ContainsKey($Matches[1])) { $o.Phase = $SectionPhase[$Matches[1]] }
        $items.Add($o)
    }
    #Sizing option (see Get-ALFPlanSizingChoice). Fasttrack, and a plan with no option chosen yet, always load with
    #the recorded fasttrack values, locked, even if LabValues.json was edited by hand. A missing SizingPresets.json is
    #created from this plan's sizing; without usable Fast Track values the rows keep the plan's values.
    Update-SizingPresets | Out-Null
    $script:SizingMode = Get-ALFPlanSizingChoice $script:LabData
    $enforced = if ($script:SizingMode -in '', 'Fasttrack') { $script:SizingPresets['Fasttrack'] } else { $null }
    if ($script:SizingMode -in '', 'Fasttrack' -and -not $enforced) { Write-Log "WARNING: the Fast Track values can't be used ($($script:SizingPresetProblems['Fasttrack'])). The sizing rows keep this plan's values; fix $SizingPresetsFile or choose another sizing option." }
    $reset = @(Set-ALFSizingModeValues $items $script:SizingMode $enforced)
    Update-SuperHostRows
    $script:SuperHostTypeShown = [string]($items | Where-Object Key -eq 'SuperHostType' | Select-Object -First 1).Value
    if (-not $script:SizingMode) { Write-Log "Choose a sizing option with the three buttons at the top. Until you do, the $(Get-SizingModeTitle 'Fasttrack') values are filled in and locked." }
    elseif ($reset.Count) { Write-Log "$(Get-SizingModeTitle 'Fasttrack'): sizing reset to its recorded values ($($reset -join '; '))." }
    Update-SizingModeButtons

    #Folders - default to the folder this tool is in, and a "Rollout" folder beside it
    $folders = Resolve-ALFRolloutFolders ([string]$script:LabData.Settings.TemplateFolder) ([string]$script:LabData.Settings.RolloutFolder) $PSScriptRoot $ALFVersion
    $ui.txtTemplates.Text = $folders.TemplateFolder
    $ui.txtRollout.Text   = $folders.RolloutFolder
    if ($folders.Note) { Write-Log $folders.Note }
    $script:AppliedIdentifier = $identifier
    $ui.txtIdentifier.Text = $identifier
    Set-ClusterIdentifier -Quiet | Out-Null

    $ui.txtTitle.Text   = "1. ALF Lab Builder - Planning Console"
    $ui.txtVersion.Text = "Version $ALFVersion"
    if ($script:LabData.Version -and $script:LabData.Version -ne $ALFVersion) {
        Write-Log "Note: LabValues.json is from version $($script:LabData.Version); the Lab Builder is version $ALFVersion."
    }
    #Your time zone: empty means "use this PC's time zone"
    $tz = $items | Where-Object Key -eq "TimeZone"
    if ($tz -and [string]::IsNullOrWhiteSpace($tz.Value)) {
        $tz.Value = (Get-TimeZone).Id
        Write-Log "Your time zone set from this PC: $($tz.Value). Select Save to keep it, or type a different one."
    }
    $window.Title     = "1. ALF Lab Builder - Planning Console  (v$ALFVersion)"
    $ui.txtFile.Text  = "Values file: $ValuesFile"
    Update-Commands
    Test-Values -Quiet | Out-Null
    $script:Snapshot = Get-CurrentJson
    Write-Log "Loaded $($items.Count) values from $ValuesFile"
}

function Save-Values {
    if (-not (Set-ClusterIdentifier)) { return }
    #Saves ONLY the values, identifier, naming templates and folders. Names, descriptions, rules and order are re-read from
    #the file on disk, so an older open window can't overwrite an updated LabValues.json.
    $ui.grid.CommitEdit([System.Windows.Controls.DataGridEditingUnit]::Row, $true) | Out-Null
    $onScreen = @{}
    foreach ($i in $items) { if ($i.Type -notin @("reminder", "info", "command", "cli")) { $onScreen[$i.Key] = $i.Value } }

    $disk = Get-Content $ValuesFile -Raw | ConvertFrom-Json
    Initialize-ALFHostSizingPlan $disk
    Initialize-ALFGuestSizingPlan $disk
    Initialize-ALFNodeCountPlan $disk
    Initialize-ALFDomainPlan $disk
    Initialize-ALFImagePlan $disk
    Initialize-ALFPlanSections $disk
    Initialize-ALFSuperHostPlan $disk
    foreach ($v in @($disk.Values)) {
        if ($onScreen.ContainsKey($v.Key)) { $v.Value = $onScreen[$v.Key] }
        $row = $items | Where-Object Key -eq $v.Key | Select-Object -First 1
        if ($row -and $IdentifierTemplates.Contains($row.Key)) {
            $row.IdentifierTemplate = Get-ClusterNamingTemplate $row $script:AppliedIdentifier
            $v | Add-Member -NotePropertyName IdentifierTemplate -NotePropertyValue $row.IdentifierTemplate -Force
        }
    }
    $disk | Add-Member -NotePropertyName Version -NotePropertyValue $ALFVersion -Force
    $disk | Add-Member -NotePropertyName ClusterIdentifier -NotePropertyValue $script:AppliedIdentifier -Force
    $disk | Add-Member -NotePropertyName SizingMode -NotePropertyValue ([string]$script:SizingMode) -Force
    if (-not $disk.Settings) {
        $disk | Add-Member -NotePropertyName Settings -NotePropertyValue ([pscustomobject]@{ TemplateFolder = ""; RolloutFolder = "" })
    }
    $disk.Settings.TemplateFolder = $ui.txtTemplates.Text
    $disk.Settings.RolloutFolder  = $ui.txtRollout.Text
    Set-Content -Path $ValuesFile -Value ($disk | ConvertTo-Json -Depth 6) -Encoding UTF8

    $script:Snapshot = Get-CurrentJson
    Write-Log "Saved $($items.Count) values to $ValuesFile"
    foreach ($sec in @($items | Where-Object { $_.Type -eq "secret" -and $_.Value })) {
        Write-Log "WARNING: '$($sec.Label)' is saved in plain text in this file. The security of the JSON file is your responsibility."
    }
}

#The plan's sizing option: '' = none chosen yet (a new plan), otherwise Fasttrack, Starter or Crazy.
#Plans saved before 2.2.00 have no SizingMode and use the starter template (the checks they were planned with).
function Get-ALFPlanSizingChoice($Plan) {
    $saved = if ($Plan) { $Plan.PSObject.Properties['SizingMode'] } else { $null }
    if (-not $saved) { return 'Starter' }
    if ([string]::IsNullOrWhiteSpace([string]$saved.Value)) { return '' }
    return Get-ALFSizingMode ([string]$saved.Value)
}

#Sizing options. Applies the option's recorded values to the sizing rows ($Preset; none for Let's get crazy!!,
#or when only the locks should change) and locks the rows for Fasttrack, and while no option is chosen ('').
#An on-premises Super Host's vCPUs, RAM and reserve are the server's: they are never locked, and values recorded
#for an Azure VM don't overwrite them. Values recorded for an on-premises host (HostVMSize Custom (on-premises))
#choose on-premises, unless -KeepHostType (the Super Host type was just picked).
#Returns the changes as 'Label: old -> new'. With -Preview nothing is changed.
function Set-ALFSizingModeValues($Rows, [string]$Mode, $Preset, [switch]$Preview, [switch]$KeepHostType) {
    $keys = @(Get-ALFSizingKeys)
    $hostKeys = @('HostAvailableVcpus', 'HostMemoryGB', 'HostMemoryReserveGB')
    $locked = [string]::IsNullOrWhiteSpace($Mode) -or (Get-ALFSizingMode $Mode) -eq 'Fasttrack'
    $changes = @()
    $type = @($Rows | Where-Object Key -eq 'SuperHostType') | Select-Object -First 1
    $presetOnPremises = $Preset -and [string]$Preset['HostVMSize'] -eq 'Custom (on-premises)'
    $planOnPremises = $type -and [string]$type.Value -eq 'OnPremises'
    if ($presetOnPremises -and $type -and -not $planOnPremises -and -not $KeepHostType) {
        $changes += "$($type.Label): $($type.Value) -> OnPremises"
        if (-not $Preview) { $type.Value = 'OnPremises' }
        $planOnPremises = $true
    }
    foreach ($row in @($Rows)) {
        if ($row.Key -notin $keys) { continue }
        $hostRow = $row.Key -in $hostKeys
        #Custom (on-premises) is not an Azure size; the plan keeps its (greyed-out) SKU. Host values only fit the same host type.
        $apply = $Preset -and -not ($row.Key -eq 'HostVMSize' -and $presetOnPremises) -and -not ($hostRow -and $planOnPremises -ne $presetOnPremises)
        if ($apply -and [string]$row.Value -cne [string]$Preset[$row.Key]) {
            $changes += "$($row.Label): $($row.Value) -> $($Preset[$row.Key])"
            if (-not $Preview) { $row.Value = [string]$Preset[$row.Key] }
        }
        if (-not $Preview) { $row.Locked = $locked -and -not ($hostRow -and ($planOnPremises -or $presetOnPremises)) }
    }
    return $changes
}

#Recorded fasttrack/starter values must pass the starter template checks offline, so a locked fasttrack plan
#is never stuck invalid: the host size must be built in (or Custom) for its vCPU maximum and RAM to be known.
#Returns '' when the values are usable, otherwise the reason.
function Test-ALFSizingPreset($Preset) {
    foreach ($key in Get-ALFSizingKeys) {
        if ([string]::IsNullOrWhiteSpace([string]$Preset[$key])) { return "$key has no value." }
    }
    $size = [string]$Preset['HostVMSize']
    if ($size -ne 'Custom (on-premises)' -and -not (Get-ALFKnownHostSize $size)) {
        return "$size is not a built-in size. Use Standard_D48als_v7, another built-in size or Custom (on-premises) (an on-premises Super Host), so the values work without signing in to Azure."
    }
    try {
        Test-ALFHostSizing $size ([string]$Preset['HostAvailableVcpus']) $null | Out-Null
        $values = @{ SizingMode = 'Starter' }
        foreach ($key in Get-ALFSizingKeys) { $values[$key] = [string]$Preset[$key] }
        Test-ALFLabSizing $values $null | Out-Null
    }
    catch { return $_.Exception.Message }
    return ''
}

#Reads the fasttrack and starter template values from SizingPresets.json. There are no built-in values: an option
#is in Presets only when the file has it and it passes Test-ALFSizingPreset; otherwise Problems says why.
#Missing is true when the file does not exist.
function Read-ALFSizingPresets([string]$Path) {
    $presets = @{}
    $problems = @{}
    $file = $null
    $missing = -not ($Path -and (Test-Path -LiteralPath $Path))
    $fileProblem = ''
    if ($missing) { $fileProblem = "$Path was not found" }
    else {
        try { $file = Get-Content -LiteralPath $Path -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop }
        catch { $fileProblem = "$Path could not be read: $($_.Exception.Message)" }
    }
    foreach ($mode in 'Fasttrack', 'Starter') {
        if ($fileProblem) { $problems[$mode] = $fileProblem; continue }
        $saved = if ($file -and $file.PSObject.Properties[$mode]) { $file.$mode } else { $null }
        if (-not $saved) { $problems[$mode] = "$Path has no $mode values"; continue }
        $candidate = [ordered]@{}
        foreach ($key in Get-ALFSizingKeys) { $candidate[$key] = if ($saved.PSObject.Properties[$key]) { ([string]$saved.$key).Trim() } else { '' } }
        $problem = Test-ALFSizingPreset $candidate
        if ($problem) { $problems[$mode] = "the $mode values in $Path are not usable: $problem" }
        else { $presets[$mode] = $candidate }
    }
    return [pscustomobject]@{ Presets = $presets; Problems = $problems; Missing = $missing }
}

#Writes the given options ($Presets: Fasttrack and/or Starter) to SizingPresets.json. An option not given keeps
#what the file already has, even if it is not usable, so saving one never loses the other.
function Write-ALFSizingPresets([string]$Path, $Presets) {
    $existing = $null
    if (Test-Path -LiteralPath $Path) { try { $existing = Get-Content -LiteralPath $Path -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop } catch { } }
    $doc = [ordered]@{
        Notes = 'Values the Planning Console sizing buttons apply - there are no built-in values. Right-click a button to save the current sizing, or edit here: the buttons read this file again each time they are clicked. Fasttrack locks them; the starter template applies them and leaves them editable. HostVMSize must be a built-in size, or Custom (on-premises) to choose an on-premises Super Host. If this file is missing, the Planning Console creates it from the current plan''s sizing.'
    }
    foreach ($mode in 'Fasttrack', 'Starter') {
        if ($Presets.Contains($mode)) { $doc[$mode] = $Presets[$mode] }
        elseif ($existing -and $existing.PSObject.Properties[$mode]) { $doc[$mode] = $existing.$mode }
    }
    $json = ($doc | ConvertTo-Json -Depth 4) -replace "(?<!`r)`n", "`r`n"
    [IO.File]::WriteAllText($Path, $json + "`r`n", [Text.UTF8Encoding]::new($true))
}

function Format-ALFSizingPreset($Preset) {
    $hostSize = if ([string]$Preset.HostVMSize -eq 'Custom (on-premises)') { 'On-premises Super Host' } else { $Preset.HostVMSize }
    "$hostSize, $($Preset.HostAvailableVcpus) vCPUs, $($Preset.HostMemoryGB) GB RAM ($($Preset.HostMemoryReserveGB) GB reserved); " +
    "DC $($Preset.DCVcpus) vCPUs/$($Preset.DCMemoryGB) GB; admin station $($Preset.AdminVcpus) vCPUs/$($Preset.AdminMemoryGB) GB; " +
    "$($Preset.NodeCount) nodes at $($Preset.NodeVcpus) vCPUs/$($Preset.NodeMemoryGB) GB each"
}

#The fasttrack title follows its recorded number of nodes.
function Get-SizingModeTitle([string]$Mode) {
    switch (Get-ALFSizingMode $Mode) {
        'Fasttrack' { if ($script:SizingPresets['Fasttrack']) { "$($script:SizingPresets['Fasttrack'].NodeCount)-Node Azure Local Fast Track" } else { 'Azure Local Fast Track' } }
        'Starter'   { 'Azure Local starter template' }
        'Crazy'     { "Let's get crazy!!" }
    }
}

#The current plan's sizing as Fast Track/starter values. An on-premises Super Host is recorded as Custom (on-premises):
#no SKU RAM to match, and applying it chooses on-premises.
function Get-CurrentSizingPreset {
    $preset = [ordered]@{}
    foreach ($key in Get-ALFSizingKeys) { $preset[$key] = ([string]($items | Where-Object Key -eq $key | Select-Object -First 1).Value).Trim() }
    if (Test-OnPremisesPlan) { $preset['HostVMSize'] = 'Custom (on-premises)' }
    return $preset
}

#Reads SizingPresets.json into $script:SizingPresets (usable options) and $script:SizingPresetProblems (why not).
#A missing file is created from the current plan's sizing, for both options, when that sizing passes the checks.
function Update-SizingPresets {
    $read = Read-ALFSizingPresets $SizingPresetsFile
    if ($read.Missing -and $items.Count) {
        $current = Get-CurrentSizingPreset
        $problem = Test-ALFSizingPreset $current
        if ($problem) { Write-Log "WARNING: $SizingPresetsFile was not found, and this plan's sizing can't be used to create it: $problem" }
        else {
            Write-ALFSizingPresets $SizingPresetsFile @{ Fasttrack = $current; Starter = $current }
            Write-Log "Created $SizingPresetsFile from this plan's sizing (Fast Track and starter template): $(Format-ALFSizingPreset $current). Right-click either button to change them."
            $read = Read-ALFSizingPresets $SizingPresetsFile
        }
    }
    elseif (-not $read.Missing) {
        foreach ($mode in $read.Problems.Keys) {
            if ($script:SizingPresetProblems[$mode] -cne $read.Problems[$mode]) { Write-Log "WARNING: $($read.Problems[$mode])" }
        }
    }
    $script:SizingPresets = $read.Presets
    $script:SizingPresetProblems = $read.Problems
    return $read
}

#Super Host type (section 2): OnPremises greys out the Azure-only rows (Get-ALFAzureHostKeys); their values are kept
function Test-OnPremisesPlan {
    return [string](@($items | Where-Object Key -eq 'SuperHostType') | Select-Object -First 1).Value -eq 'OnPremises'
}

function Update-SuperHostRows {
    $onPremises = Test-OnPremisesPlan
    $keys = @(Get-ALFAzureHostKeys)
    foreach ($i in $items) { if ($i.Key -in $keys) { $i.NotApplicable = $onPremises } }
}

#A Super Host type option button was clicked (or set when the plan loaded)
function Update-SuperHostType {
    $type = @($items | Where-Object Key -eq 'SuperHostType') | Select-Object -First 1
    if (-not $type) { return }
    Update-SuperHostRows
    #On-premises unlocks the host vCPUs/RAM/reserve; back on Azure VM, Fast Track (or no option yet) sets and locks them again
    if ([string]$script:SizingMode -in '', 'Fasttrack') { Update-SizingPresets | Out-Null; Update-SizingModeButtons }
    $enforced = if ([string]$script:SizingMode -in '', 'Fasttrack') { $script:SizingPresets['Fasttrack'] } else { $null }
    $relocked = @(Set-ALFSizingModeValues $items $script:SizingMode $enforced -KeepHostType)
    if ([string]$type.Value -ne [string]$script:SuperHostTypeShown) {
        $script:SuperHostTypeShown = [string]$type.Value
        if ($type.Value -eq 'OnPremises') { Write-Log 'Super Host type: On-premises Windows Server with Hyper-V. Type in its vCPUs, RAM and reserve for this lab (they are not locked by the sizing options); the Azure-only rows are greyed out (their values are kept) and script 00 is skipped.' }
        else { Write-Log 'Super Host type: Azure VM. Pick the Host VM size (SKU); script 00 or the Azure CLI rows create the Super Host.' }
        foreach ($change in $relocked) { Write-Log "  $change" }
    }
    Set-GuidedHostSize
    Update-Commands
    Test-Values -Quiet | Out-Null
    Update-Details
}

#Azure Local starter template: picking a built-in or refreshed Azure size fills in its RAM and caps
#Available vCPUs at its maximum, so the plan matches the SKU without retyping.
function Set-GuidedHostSize {
    if ((Get-ALFSizingMode $script:SizingMode) -ne 'Starter') { return }
    if (Test-OnPremisesPlan) { return }
    $size   = $items | Where-Object Key -eq 'HostVMSize' | Select-Object -First 1
    $memory = $items | Where-Object Key -eq 'HostMemoryGB' | Select-Object -First 1
    $cpus   = $items | Where-Object Key -eq 'HostAvailableVcpus' | Select-Object -First 1
    if (-not $size -or -not $memory -or -not $cpus) { return }
    $subscription = ($items | Where-Object Key -eq 'SubscriptionId').Value
    $region = ($items | Where-Object Key -eq 'ArcRegion').Value
    $sku = if ($script:HostSkuContext -ceq "$subscription|$region") { $script:HostSkus | Where-Object name -ceq $size.Value | Select-Object -First 1 } else { $null }
    $spec = Get-ALFHostSizeSpec $size.Value $sku
    if (-not $spec) { return }
    if ([string]$memory.Value -cne [string]$spec.MemoryGB) {
        Write-Log "Starter template: $($size.Value) has $($spec.MemoryGB) GB RAM, so SuperHost RAM is now $($spec.MemoryGB) (was $($memory.Value))."
        $memory.Value = [string]$spec.MemoryGB
    }
    $count = 0
    if ([int]::TryParse([string]$cpus.Value, [ref]$count) -and $count -gt $spec.Vcpus) {
        Write-Log "Starter template: $($size.Value) has at most $($spec.Vcpus) vCPUs, so Available vCPUs is now $($spec.Vcpus) (was $count)."
        $cpus.Value = [string]$spec.Vcpus
    }
}

#No option chosen yet: all three show their light tint. Then the chosen one is dark and the other two are grey.
function Update-SizingModeButtons {
    $mode = [string]$script:SizingMode
    $buttons = @{ Fasttrack = $ui.btnModeFasttrack; Starter = $ui.btnModeStarter; Crazy = $ui.btnModeCrazy }
    foreach ($name in $buttons.Keys) {
        $buttons[$name].Tag = if (-not $mode) { $null } elseif ($name -eq $mode) { 'Selected' } else { 'Muted' }
    }
    $ui.txtFasttrackTitle.Text = Get-SizingModeTitle 'Fasttrack'
    $fastText = if ($script:SizingPresets['Fasttrack']) { Format-ALFSizingPreset $script:SizingPresets['Fasttrack'] } else { "(none usable: $($script:SizingPresetProblems['Fasttrack']))" }
    $starterText = if ($script:SizingPresets['Starter']) { Format-ALFSizingPreset $script:SizingPresets['Starter'] } else { "(none usable: $($script:SizingPresetProblems['Starter']))" }
    $ui.btnModeFasttrack.ToolTip = "Sets the values in SizingPresets.json and locks the sizing rows in sections 2 and 4: $fastText.`nThe file is read again when you click.`nRight-click to save the current sizing as the Fast Track values."
    $ui.btnModeStarter.ToolTip = "Sets the values in SizingPresets.json (asking first if they change yours) and unlocks the sizing rows: $starterText. The lab minimums and recommendations apply, and picking a built-in or refreshed Azure size fills in its SuperHost RAM and caps Available vCPUs at its maximum.`nThe file is read again when you click.`nRight-click to save the current sizing as the starter template values."
}

function Select-SizingMode([string]$Mode) {
    $ui.grid.CommitEdit([System.Windows.Controls.DataGridEditingUnit]::Row, $true) | Out-Null
    $Mode = Get-ALFSizingMode $Mode
    $preset = $null
    if ($Mode -in 'Fasttrack', 'Starter') {
        #Read the file again so edits made since the plan loaded are used
        Update-SizingPresets | Out-Null
        Update-SizingModeButtons
        $preset = $script:SizingPresets[$Mode]
        if (-not $preset) {
            $problem = $script:SizingPresetProblems[$Mode]
            Write-Log "Sizing option not changed: $problem"
            [System.Windows.MessageBox]::Show("$(Get-SizingModeTitle $Mode) can't be used:`n`n$problem`n`nFix $SizingPresetsFile (right-click the button and choose Open SizingPresets.json, or Save current sizing), then click the button again.",
                "1. ALF Lab Builder - Planning Console", "OK", "Warning") | Out-Null
            return
        }
    }
    $title = Get-SizingModeTitle $Mode
    if ($preset) {
        $preview = @(Set-ALFSizingModeValues $items $Mode $preset -Preview)
        if ($preview.Count -and $Mode -eq 'Fasttrack') {
            $answer = [System.Windows.MessageBox]::Show("$title sets its values and locks the sizing rows. It changes:`n`n$($preview -join "`n")`n`nContinue?",
                "1. ALF Lab Builder - Planning Console", "YesNo", "Question")
            if ($answer -ne "Yes") { Write-Log 'Sizing option not changed.'; return }
        }
        elseif ($preview.Count) {
            $stay = if ($script:SizingMode) { "stay on $(Get-SizingModeTitle $script:SizingMode)" } else { 'choose a sizing option later' }
            $answer = [System.Windows.MessageBox]::Show("Use the $title values? They change:`n`n$($preview -join "`n")`n`nYes - use them.`nNo - keep your current values.`nCancel - $stay.",
                "1. ALF Lab Builder - Planning Console", "YesNoCancel", "Question")
            if ($answer -eq "Cancel") { Write-Log 'Sizing option not changed.'; return }
            if ($answer -eq "No") { $preset = $null }
        }
    }
    $changes = @(Set-ALFSizingModeValues $items $Mode $preset)
    $script:SizingMode = $Mode
    Update-SizingModeButtons
    switch ($Mode) {
        'Fasttrack' { Write-Log "Sizing option: $title. Its values are set and the sizing rows in sections 2 and 4 are locked; choose another option to change them." }
        'Starter'   { Write-Log "Sizing option: $title. The sizing rows are unlocked; the lab minimums and recommendations apply, and picking an Azure size fills in its RAM and vCPU limit." }
        'Crazy'     { Write-Log "Sizing option: $title No lab minimums, recommendations or SKU RAM match, here and in scripts 00, 04dc, 04adm and 10. Guests must still fit the SuperHost RAM and vCPUs." }
    }
    foreach ($change in $changes) { Write-Log "  $change" }
    Update-SuperHostRows
    if ($Mode -eq 'Starter') { Set-GuidedHostSize }
    Update-HostSizingStatus | Out-Null
    Update-LabSizingStatus | Out-Null
    Update-Commands
    Update-Details
}

#Right-click menu of the fasttrack and starter template buttons
function Save-SizingPreset([string]$Mode) {
    $ui.grid.CommitEdit([System.Windows.Controls.DataGridEditingUnit]::Row, $true) | Out-Null
    $title = Get-SizingModeTitle $Mode
    $preset = Get-CurrentSizingPreset
    $problem = Test-ALFSizingPreset $preset
    if ($problem) {
        Write-Log "The $title values were not saved: $problem"
        [System.Windows.MessageBox]::Show("The current sizing can't be saved as the $title values:`n`n$problem", "1. ALF Lab Builder - Planning Console", "OK", "Warning") | Out-Null
        return
    }
    $answer = [System.Windows.MessageBox]::Show("Save the current sizing as the $title values?`n`n$(Format-ALFSizingPreset $preset)`n`nThey are saved in $SizingPresetsFile and used by every plan opened with this Planning Console.",
        "1. ALF Lab Builder - Planning Console", "YesNo", "Question")
    if ($answer -ne "Yes") { Write-Log "The $title values were not changed."; return }
    Write-ALFSizingPresets $SizingPresetsFile @{ $Mode = $preset }
    Update-SizingPresets | Out-Null
    Write-Log "Saved the $(Get-SizingModeTitle $Mode) values in ${SizingPresetsFile}: $(Format-ALFSizingPreset $preset)"
    #A plan on fasttrack, or with no option chosen yet, always has the fasttrack values
    if ($Mode -eq 'Fasttrack' -and [string]$script:SizingMode -in '', 'Fasttrack') {
        foreach ($change in @(Set-ALFSizingModeValues $items 'Fasttrack' $preset)) { Write-Log "  $change" }
        Update-SuperHostRows
        Update-HostSizingStatus | Out-Null
        Update-LabSizingStatus | Out-Null
        Update-Commands
    }
    Update-SizingModeButtons
}

#A missing file is created from the current plan's sizing (even sizing the checks reject, so it can be edited)
function Open-SizingPresets {
    if (-not (Test-Path -LiteralPath $SizingPresetsFile)) {
        $current = Get-CurrentSizingPreset
        Write-ALFSizingPresets $SizingPresetsFile @{ Fasttrack = $current; Starter = $current }
        Write-Log "Created $SizingPresetsFile from this plan's sizing."
    }
    Start-Process notepad.exe "`"$SizingPresetsFile`""
    Write-Log "Opened $SizingPresetsFile in Notepad. Save it there; the Fast Track and starter template buttons read it again when clicked."
}

function New-SizingPresetMenu([string]$Mode) {
    $label = if ($Mode -eq 'Fasttrack') { 'Fast Track' } else { 'starter template' }
    $menu = New-Object System.Windows.Controls.ContextMenu
    foreach ($entry in @(
        @{ Header = "Save current sizing as the $label values"; Action = 'Save' },
        @{ Header = 'Open SizingPresets.json'; Action = 'Open' })) {
        $item = New-Object System.Windows.Controls.MenuItem
        $item.Header = $entry.Header
        $item.Tag = "$Mode|$($entry.Action)"
        $item.Add_Click({
            param($sender, $e)
            $mode, $action = ([string]$sender.Tag).Split('|')
            switch ($action) {
                'Save'  { Save-SizingPreset $mode }
                'Open'  { Open-SizingPresets }
            }
        })
        $menu.Items.Add($item) | Out-Null
    }
    return $menu
}

function Refresh-HostSizes {
    $script:HostSkus = @()
    $script:HostSkuContext = ''
    try {
        $subscription = ($items | Where-Object Key -eq 'SubscriptionId').Value
        #The host VM is created in the plan's Region (ArcRegion), so sizes are read for that region.
        $region = ($items | Where-Object Key -eq 'ArcRegion').Value
        $window.Cursor = [System.Windows.Input.Cursors]::Wait
        $skus = @(Get-ALFHostSkus $subscription $region)
        if (-not $skus.Count) { throw "Azure returned no eligible sizes in $region. Check region, subscription access and SKU restrictions." }
        $script:HostSkus = $skus
        $script:HostSkuContext = "$subscription|$region"
        $row = $items | Where-Object Key -eq 'HostVMSize'
        $selectedSize = $row.Value
        $row.Choices.Clear()
        foreach ($choice in Get-ALFHostSizeChoices $selectedSize $skus) { $row.Choices.Add($choice) }
        $row.Value = $selectedSize
        Write-Log "Loaded $($skus.Count) lab-compatible Azure sizes in $region. Capacity and quota must still be checked before deployment."
    }
    catch { Write-Log "Host sizes not refreshed: $($_.Exception.Message)" }
    finally {
        $window.Cursor = $null
        Update-HostSizingStatus | Out-Null
        Update-LabSizingStatus | Out-Null
    }
}

function Update-HostSizingStatus {
    $size = $items | Where-Object Key -eq 'HostVMSize'
    $count = $items | Where-Object Key -eq 'HostAvailableVcpus'
    if (-not $size -or -not $count) { return $false }
    $subscription = ($items | Where-Object Key -eq 'SubscriptionId').Value
    $region = ($items | Where-Object Key -eq 'ArcRegion').Value
    $sku = if ($script:HostSkuContext -ceq "$subscription|$region") { $script:HostSkus | Where-Object name -ceq $size.Value | Select-Object -First 1 } else { $null }
    #On-premises: the Azure size is greyed out and the vCPUs are the server's, with no SKU maximum
    $onPremises = (Test-OnPremisesPlan) -or $size.Value -eq 'Custom (on-premises)'
    try {
        if ($onPremises) {
            Test-ALFHostSizing 'Custom (on-premises)' $count.Value $null | Out-Null
            $size.Status = 'Not applicable'
            $count.Status = "$($count.Value) entered"
            $count.Hint = 'Manually entered logical processors available to this lab on an existing on-premises Windows/Hyper-V host. No Azure SKU maximum applies. Actual host capacity is checked before guest creation.'
            return $true
        }
        $maximum = Test-ALFHostSizing $size.Value $count.Value $sku
        $warning = Get-ALFHostSizingWarning $size.Value $count.Value $sku
        $size.Status = if ($warning) { 'Check Azure' } else { 'Azure listed' }
        $count.Status = "$($count.Value) / $maximum max"
        $count.Hint = "Maximum $maximum. This is the requested available vCPU count, not a promise of Azure acceptance. Base VM price is unchanged; check quota separately. $warning"
        return $true
    }
    catch {
        $size.Status = 'Check sizing'
        $count.Status = 'Invalid sizing'
        $count.Hint = $_.Exception.Message
        return $false
    }
}

function Write-HostSizingWarning {
    $row = $items | Where-Object Key -eq 'HostVMSize'
    if ($row.Status -eq 'Check Azure') {
        Write-Log ('HOST SIZING WARNING: ' + ($items | Where-Object Key -eq 'HostAvailableVcpus').Hint)
    }
}

function Update-LabSizingStatus {
    $script:LabSizingWarning = ''
    $map = @{}
    foreach ($row in $items) { $map[$row.Key] = $row.Value }
    $map['SizingMode'] = Get-ALFSizingMode $script:SizingMode
    $crazy = $map['SizingMode'] -eq 'Crazy'
    foreach ($field in Get-ALFGuestSizingFields) {
        $row = $items | Where-Object Key -eq $field.Key | Select-Object -First 1
        if ($row) {
            $number = 0
            $minimum = if ($crazy) { 1 } else { $field.Minimum }
            $row.Status = if (-not ($row.Value -match '^[1-9][0-9]*$' -and [int]::TryParse($row.Value, [ref]$number) -and $number -ge $minimum)) { 'Invalid sizing' }
                elseif (-not $crazy -and $field.Recommended -and $number -lt $field.Recommended) { 'Below recommended' } else { 'OK' }
            $row.Hint = $field.Detail
        }
    }
    $countRow = $items | Where-Object Key -eq 'NodeCount' | Select-Object -First 1
    if ($countRow) {
        $default = Get-ALFNodeCountRow ''
        $countRow.Status = if ($countRow.Value -match $default.Pattern) { 'OK' } else { 'Check rule' }
        $countRow.Hint = $default.Hint
    }
    $subscription = $map.SubscriptionId
    $sku = if ($script:HostSkuContext -ceq "$subscription|$($map.ArcRegion)") { $script:HostSkus | Where-Object name -ceq $map.HostVMSize | Select-Object -First 1 } else { $null }
    try {
        $budget = Test-ALFLabSizing $map $sku
        $script:LabSizingWarning = $budget.Warning
        $choose = if (-not $script:SizingMode) { 'Choose a sizing option above (the Fast Track values are shown until you do). ' } else { '' }
        $script:SizingSummaryText = "$choose$($budget.NodeCount) nodes: $($budget.GuestMemoryGB) / $($budget.AllocatableMemoryGB) GB guest RAM; $($budget.RemainingHostMemoryGB) GB remains for SuperHost ($($budget.HostReserveGB) GB reserved). $($budget.GuestVcpus) guest vCPUs / $($budget.HostVcpus) host vCPUs. $($budget.Warning)"
        $script:SizingSummaryColor = if ($budget.Warning) { '#8A6100' } else { '#107C10' }
        Update-SizingChart $map
        return $true
    }
    catch {
        $fieldKey = $_.Exception.Data['Field']
        $row = $items | Where-Object Key -eq $fieldKey | Select-Object -First 1
        if ($row) { $row.Status = 'Invalid sizing'; $row.Hint = $_.Exception.Message }
        $script:SizingSummaryText = 'INVALID LAB SIZING: ' + $_.Exception.Message
        $script:SizingSummaryColor = '#A4262C'
        Update-SizingChart $map
        return $false
    }
}

#The Super Host sizing chart after section 4: the summary line, then a stacked bar each for RAM and vCPUs with a
#segment per VM type (DC, admin station, all nodes; RAM also the SuperHost reserve). The white rest of a bar is free.
#When the VMs need more than the SuperHost has, the bar is scaled to the need and a marker shows the SuperHost's
#capacity, with the part past it tinted (red for RAM - guest creation stops; amber for vCPUs - they are shared).
#Unreadable numbers count as 0, so an invalid plan still shows what is assigned.
function Get-ALFSizingChart($Values, [string]$Text, [string]$Color, [double]$TrackWidth = 560) {
    $n = @{}
    foreach ($key in 'HostAvailableVcpus', 'HostMemoryGB', 'HostMemoryReserveGB', 'DCVcpus', 'DCMemoryGB', 'AdminVcpus', 'AdminMemoryGB', 'NodeVcpus', 'NodeMemoryGB', 'NodeCount') {
        $number = 0
        $n[$key] = if ([int]::TryParse(([string]$Values[$key]).Trim(), [ref]$number) -and $number -gt 0) { $number } else { 0 }
    }
    $nodes = if ($n.NodeCount -ge 2 -and $n.NodeCount -le 16) { $n.NodeCount } else { 2 }
    $colors = @{ DC = '#2B88D8'; Admin = '#8764B8'; Nodes = '#038387'; Reserve = '#8A8886' }
    $culture = [Globalization.CultureInfo]::InvariantCulture
    function New-ALFChartBar([string]$Label, [int]$Capacity, $Parts, [string]$Detail, [string]$OverColor, [string]$OverTip) {
        $used = 0; foreach ($part in $Parts) { $used += $part.Value }
        $scale = [double][math]::Max([math]::Max($Capacity, $used), 1)
        $over = $used -gt $Capacity -and $Capacity -gt 0
        $markerX = if ($over) { [math]::Round($Capacity / $scale * $TrackWidth, 1) } else { 0 }
        [pscustomobject]@{
            Label = $Label; Detail = $Detail; TrackWidth = $TrackWidth
            Segments = @($Parts | Where-Object { $_.Value -gt 0 } | ForEach-Object { [pscustomobject]@{ Width = [math]::Round($_.Value / $scale * $TrackWidth, 1); Color = $_.Color; Tip = $_.Tip } })
            MarkerX = $markerX; OverWidth = $(if ($over) { $TrackWidth - $markerX } else { 0 }); OverColor = $OverColor; OverTip = $OverTip
            MarkerVisibility = $(if ($over) { 'Visible' } else { 'Collapsed' })
        }
    }
    $guestRam = $n.DCMemoryGB + $n.AdminMemoryGB + $nodes * $n.NodeMemoryGB
    $neededRam = $guestRam + $n.HostMemoryReserveGB
    $ramDetail = if ($neededRam -gt $n.HostMemoryGB) { "$neededRam GB needed of $($n.HostMemoryGB) GB - $($neededRam - $n.HostMemoryGB) GB over" }
                 else { "$guestRam GB to VMs + $($n.HostMemoryReserveGB) GB reserve of $($n.HostMemoryGB) GB; $($n.HostMemoryGB - $neededRam) GB free" }
    $ram = New-ALFChartBar 'RAM (GB)' $n.HostMemoryGB @(
        @{ Value = $n.DCMemoryGB; Color = $colors.DC; Tip = "Domain controller: $($n.DCMemoryGB) GB" }
        @{ Value = $n.AdminMemoryGB; Color = $colors.Admin; Tip = "Admin station: $($n.AdminMemoryGB) GB" }
        @{ Value = $nodes * $n.NodeMemoryGB; Color = $colors.Nodes; Tip = "Azure Local nodes: $nodes x $($n.NodeMemoryGB) GB" }
        @{ Value = $n.HostMemoryReserveGB; Color = $colors.Reserve; Tip = "SuperHost reserve: $($n.HostMemoryReserveGB) GB" }
    ) $ramDetail '#80D13438' 'More RAM than the SuperHost has - guest creation stops until it fits.'
    $guestCpus = $n.DCVcpus + $n.AdminVcpus + $nodes * $n.NodeVcpus
    $cpuDetail = if ($guestCpus -gt $n.HostAvailableVcpus -and $n.HostAvailableVcpus -gt 0) { "$guestCpus vCPUs assigned to $($n.HostAvailableVcpus) host vCPUs - shared ($(([math]::Round($guestCpus / $n.HostAvailableVcpus, 1)).ToString($culture))x)" }
                 else { "$guestCpus of $($n.HostAvailableVcpus) vCPUs assigned; $([math]::Max($n.HostAvailableVcpus - $guestCpus, 0)) free" }
    $cpu = New-ALFChartBar 'vCPUs' $n.HostAvailableVcpus @(
        @{ Value = $n.DCVcpus; Color = $colors.DC; Tip = "Domain controller: $($n.DCVcpus) vCPUs" }
        @{ Value = $n.AdminVcpus; Color = $colors.Admin; Tip = "Admin station: $($n.AdminVcpus) vCPUs" }
        @{ Value = $nodes * $n.NodeVcpus; Color = $colors.Nodes; Tip = "Azure Local nodes: $nodes x $($n.NodeVcpus) vCPUs" }
    ) $cpuDetail '#80FFB900' 'More vCPUs than the SuperHost has - the VMs share them (overcommit).'
    [pscustomobject]@{
        Text = $Text; Color = $Color; Bars = @($ram, $cpu)
        Legend = @(
            [pscustomobject]@{ Color = $colors.DC; Text = "Domain controller: $($n.DCMemoryGB) GB, $($n.DCVcpus) vCPUs" }
            [pscustomobject]@{ Color = $colors.Admin; Text = "Admin station: $($n.AdminMemoryGB) GB, $($n.AdminVcpus) vCPUs" }
            [pscustomobject]@{ Color = $colors.Nodes; Text = "Azure Local nodes: $nodes x $($n.NodeMemoryGB) GB, $nodes x $($n.NodeVcpus) vCPUs" }
            [pscustomobject]@{ Color = $colors.Reserve; Text = "SuperHost reserve: $($n.HostMemoryReserveGB) GB" }
            [pscustomobject]@{ Color = '#FFFFFF'; Text = 'Free' }
        )
    }
}

function Update-SizingChart($Values) {
    $script:SizingChart = Get-ALFSizingChart $Values $script:SizingSummaryText $script:SizingSummaryColor
    if ($window) { $window.Tag = $script:SizingChart }
}

function Write-LabSizingWarning {
    if ($script:LabSizingWarning) { Write-Log ('LAB SIZING WARNING: ' + $script:LabSizingWarning) }
}

function Expand-LabTemplate([string]$Text) {
    #Replaces {{Key}} with its value; a missing value becomes <Key> so it's easy to spot
    $map = @{}
    foreach ($i in $items) { if ($i.Type -notin @("command", "cli", "reminder", "info")) { $map[$i.Key] = $i.Value } }
    return [regex]::Replace($Text, '\{\{([A-Za-z0-9_]+)\}\}', {
        param($m)
        $k = $m.Groups[1].Value
        if ($map.ContainsKey($k) -and $map[$k]) { $map[$k] } else { "<" + $k + ">" }
    })
}

function Get-CommandFilePath($Item) {
    return Join-Path $ui.txtRollout.Text $Item.Command
}

function Update-Commands {
    #Command rows point at a text template (e.g. AzurePrep-Commands.txt) in the templates folder.
    #Shows where the filled-in file will be created, and the filled-in text in the help panel.
    #One-line Azure CLI rows: the command, filled in, shown right in the table
    foreach ($i in $items | Where-Object Type -eq "cli") {
        if ($i.Key -in 'CliCreateHostVM', 'CliCreateHostRG' -and ((Test-OnPremisesPlan) -or ($items | Where-Object Key -eq 'HostVMSize').Value -eq 'Custom (on-premises)')) {
            $i.Value = if ($i.Key -eq 'CliCreateHostRG') { 'Not applicable - an on-premises Super Host needs no Azure host VM resource group.' } else { 'Not applicable - use your existing on-premises SuperHost; skip Azure host creation (script 00).' }
            $i.Example = $i.Value
            $i.Status = 'Not applicable'
            continue
        }
        $i.Value   = Expand-LabTemplate $i.Command
        $i.Example = $i.Value
        if ($i.Key -in 'CliCreateHostVM', 'CliCreateHostRG') {
            $i.Status = if ($i.Value -match "<[A-Za-z][A-Za-z0-9_]+>") { 'Fill values' } else { 'Copy' }
        }
    }
    foreach ($i in $items | Where-Object Type -eq "command") {
        $tplFile = Join-Path $ui.txtTemplates.Text $i.Command
        if (-not (Test-Path $tplFile)) {
            $i.Value = "Template not found: $($i.Command)"; $i.Example = ""; continue
        }
        $i.Example = Expand-LabTemplate (Get-Content $tplFile -Raw)
        $i.Value   = "Double-click to create and open $($i.Command)"
    }
}

function Test-Values([switch]$Quiet) {
    #Checks every value: empty, or doesn't match its rule. Returns the number of problems.
    $ui.grid.CommitEdit([System.Windows.Controls.DataGridEditingUnit]::Row, $true) | Out-Null
    $problems = 0
    if (-not (Set-ClusterIdentifier -Quiet:$Quiet)) { $problems++ }
    $byKey = @{}
    foreach ($i in $items) { $byKey[$i.Key] = $i }
    foreach ($i in $items) {
        #Azure-only rows of an on-premises Super Host keep their values but are not used or checked
        if ($i.NotApplicable) { $i.Status = 'Not applicable'; continue }
        #Reminder rows (passwords) are never recorded or checked
        if ($i.Type -eq "reminder") { $i.Status = "Reminder"; continue }
        if ($i.Type -eq "info")     { $i.Status = "Built-in"; continue }
        if ($i.Type -eq "cli")      {
            $i.Status = if ($i.Key -in 'CliCreateHostVM', 'CliCreateHostRG' -and ((Test-OnPremisesPlan) -or $byKey.HostVMSize.Value -eq 'Custom (on-premises)')) { 'Not applicable' } elseif ($i.Value -match "<[A-Za-z][A-Za-z0-9_]+>") { "Fill values" } else { "Copy" }
            continue
        }
        if ($i.Type -eq "command")  {
            $i.Status = if (-not $i.Example) { "No template" } elseif ($i.Example -match "<[A-Za-z][A-Za-z0-9_]+>") { "Fill values" } else { "Ready" }
            continue
        }
        $other = if ($i.DifferentFrom) { $byKey[$i.DifferentFrom] } else { $null }
        if ($i.Type -eq "secret" -and [string]::IsNullOrWhiteSpace($i.Value)) { $i.Status = "Will ask"; continue }
        if ($i.Type -eq "optional" -and [string]::IsNullOrWhiteSpace($i.Value)) { $i.Status = "Optional"; continue }
        if ([string]::IsNullOrWhiteSpace($i.Value)) {
            $i.Status = "Missing"; $problems++
            if (-not $Quiet) { Write-Log "MISSING  $($i.Label)" }
        }
        elseif ($i.Pattern -and ($i.Value -notmatch $i.Pattern)) {
            $i.Status = "Check rule"; $problems++
            if (-not $Quiet) { Write-Log "INVALID  $($i.Label) = '$($i.Value)'  ->  $($i.Hint)" }
        }
        elseif ($i.Type -eq "secret" -and $i.Value -match "'") {
            $i.Status = "Check value"; $problems++
            if (-not $Quiet) { Write-Log "INVALID  $($i.Label) can't contain a single quote (')" }
        }
        elseif ($i.Type -ne "secret" -and $i.Value -match '["$`]') {
            $i.Status = "Check value"; $problems++
            if (-not $Quiet) { Write-Log "INVALID  $($i.Label) contains a character that breaks PowerShell strings:  `"  `$  ``" }
        }
        elseif ($other -and $other.Value -and ($i.Value -eq $other.Value)) {
            $i.Status = "Duplicate"; $problems++
            if (-not $Quiet) { Write-Log "INVALID  $($i.Label) can't be the same as $($other.Label) ('$($i.Value)')" }
        }
        elseif ($i.Key -eq "TargetSolutionVersion" -and (Get-ALFTargetSolutionVersionWarning $i.Value)) {
            #LEARN: Microsoft re-releases a build with a higher revision; the Arc bootstrap then rejects the older revision
            $i.Status = "Check rule"; $problems++
            if (-not $Quiet) { Write-Log "INVALID  $($i.Label): $(Get-ALFTargetSolutionVersionWarning $i.Value)" }
        }
        elseif ($i.Key -eq "TimeZone" -and -not (Get-TimeZone -ListAvailable | Where-Object Id -eq $i.Value)) {
            #LEARN: Set-TimeZone only accepts an exact Windows ID from Get-TimeZone -ListAvailable
            $i.Status = "Check rule"; $problems++
            if (-not $Quiet) { Write-Log "INVALID  $($i.Label) '$($i.Value)' isn't a Windows time zone ID - run: Get-TimeZone -ListAvailable | Select-Object Id" }
        }
        elseif ($i.Key -eq "LCMAccountName" -and $i.Value -eq "admin") {
            $i.Status = "Check rule"; $problems++
            if (-not $Quiet) { Write-Log "INVALID  $($i.Label) can't be 'admin'" }
        }
        elseif ($i.Key -eq "OUPath" -and $byKey.DomainFqdn.Value -and $i.Value -notmatch (',' + [regex]::Escape((Get-ALFDomainDN $byKey.DomainFqdn.Value)) + '$')) {
            #LEARN: 09dc only creates the OU inside the lab domain, so the OU path must end with the domain's DC= parts
            $i.Status = "Check rule"; $problems++
            if (-not $Quiet) { Write-Log "INVALID  $($i.Label) '$($i.Value)' must end with $(Get-ALFDomainDN $byKey.DomainFqdn.Value) (the domain $($byKey.DomainFqdn.Value))" }
        }
        else { $i.Status = "OK" }
    }
    if (-not (Update-HostSizingStatus)) { $problems++; if (-not $Quiet) { Write-Log ('INVALID HOST SIZING: ' + ($items | Where-Object Key -eq 'HostAvailableVcpus').Hint) } }
    elseif (-not $Quiet) { Write-HostSizingWarning }
    if (-not (Update-LabSizingStatus)) { $problems++; if (-not $Quiet) { Write-Log $script:SizingSummaryText } }
    elseif (-not $Quiet) { Write-LabSizingWarning }
    $problems += Test-Network -Quiet:$Quiet
    if (-not $Quiet) {
        if ($problems) { Write-Log "$problems value(s) need attention." } else { Write-Log "All $($items.Count) values look good." }
    }
    return $problems
}

function ConvertTo-IPNumber([string]$Ip) {
    #192.168.44.51 -> one number, so addresses can be compared and counted
    $b = ([System.Net.IPAddress]::Parse($Ip)).GetAddressBytes()
    return ([int64]$b[0] * 16777216) + ([int64]$b[1] * 65536) + ([int64]$b[2] * 256) + [int64]$b[3]
}

function Test-Network([switch]$Quiet) {
    #Checks the IP values against each other: inside the lab network, no duplicates,
    #nothing inside the node, cluster resources or DHCP ranges, and each range is big enough.
    $problems = 0
    $subnet = $items | Where-Object Type -eq "subnet" | Select-Object -First 1
    if (-not $subnet -or $subnet.Status -ne "OK") { return 0 }

    $netIp, $bits = $subnet.Value.Split("/")
    $netStart = ConvertTo-IPNumber $netIp
    $netEnd   = $netStart + [math]::Pow(2, 32 - [int]$bits) - 1

    $ips = @($items | Where-Object { $_.Type -eq "ip" -and $_.Status -eq "OK" })
    function Set-Problem($Item, $Status, $Message) {
        $Item.Status = $Status
        if (-not $Quiet) { Write-Log "INVALID  $Message" }
    }

    #Inside the lab network (not the network or broadcast address)
    foreach ($i in $ips) {
        $n = ConvertTo-IPNumber $i.Value
        if ($n -le $netStart -or $n -ge $netEnd) {
            Set-Problem $i "Not in network" "$($i.Label) $($i.Value) is not a usable address in $($subnet.Value)"; $problems++
        }
    }

    #No two values share an address
    $ips | Group-Object Value | Where-Object Count -gt 1 | ForEach-Object {
        $labels = ($_.Group.Label) -join ", "
        foreach ($i in $_.Group) { Set-Problem $i "Duplicate" "$($_.Name) is used more than once: $labels" }
        $problems++
    }

    #Ranges: cluster resources, node IPs (one per planned node) and DHCP
    $byKey = @{}; foreach ($i in $items) { $byKey[$i.Key] = $i }
    $nodeCount = if ($byKey.NodeCount -and "$($byKey.NodeCount.Value)" -match '^([2-9]|1[0-6])$') { [int]$byKey.NodeCount.Value } else { 2 }
    $ranges = @(
        @{ Name = "cluster resources range"; Start = "InfraPoolStart"; End = "InfraPoolEnd"; Min = 6 }
        @{ Name = "node IP range";           Start = "NodeIPStart";    End = "NodeIPEnd";    Min = $nodeCount; Why = " (one per planned node)" }
        @{ Name = "DHCP range";              Start = "DhcpStart";      End = "DhcpEnd";      Min = 1 }
    )
    $okRanges = @()
    foreach ($r in $ranges) {
        $s = $byKey[$r.Start]; $e = $byKey[$r.End]
        if (-not $s -or -not $e -or $s.Status -ne "OK" -or $e.Status -ne "OK") { continue }
        $sn = ConvertTo-IPNumber $s.Value; $en = ConvertTo-IPNumber $e.Value
        if ($en -lt $sn) {
            Set-Problem $e "Check rule" "The $($r.Name) ends ($($e.Value)) before it starts ($($s.Value))"; $problems++; continue
        }
        $size = $en - $sn + 1
        if ($size -lt $r.Min) {
            Set-Problem $e "Too small" "The $($r.Name) has $size address(es) - it needs at least $($r.Min)$($r.Why)"; $problems++
        }
        $okRanges += @{ Name = $r.Name; Start = $sn; End = $en; Keys = @($r.Start, $r.End) }
    }

    #Nothing else may sit inside a range, and the ranges may not overlap
    foreach ($r in $okRanges) {
        foreach ($i in $ips) {
            if ($r.Keys -contains $i.Key -or $i.Status -ne "OK") { continue }
            $n = ConvertTo-IPNumber $i.Value
            if ($n -ge $r.Start -and $n -le $r.End) {
                Set-Problem $i "In a range" "$($i.Label) $($i.Value) is inside the $($r.Name)"; $problems++
            }
        }
    }
    for ($x = 0; $x -lt $okRanges.Count; $x++) {
        for ($y = $x + 1; $y -lt $okRanges.Count; $y++) {
            $ra = $okRanges[$x]; $rb = $okRanges[$y]
            if ($ra.Start -le $rb.End -and $rb.Start -le $ra.End) {
                Set-Problem $byKey[$rb.Keys[0]] "Overlap" "The $($rb.Name) overlaps the $($ra.Name)"; $problems++
            }
        }
    }

    #Show the size of each range when it's fine
    if (-not $Quiet) {
        foreach ($r in $okRanges) {
            Write-Log ("{0}: {1} addresses ({2} - {3})" -f $r.Name, ($r.End - $r.Start + 1), $byKey[$r.Keys[0]].Value, $byKey[$r.Keys[1]].Value)
        }
    }
    return $problems
}

function Invoke-Rollout {
    if (-not (Set-ClusterIdentifier)) { return }
    if (-not (Update-HostSizingStatus)) { Write-Log ('Rollout blocked: ' + ($items | Where-Object Key -eq 'HostAvailableVcpus').Hint); return }
    if (-not (Update-LabSizingStatus)) { Write-Log ('Rollout blocked: ' + $script:SizingSummaryText); return }
    #Secrets are rolled out inside '...' strings - a single quote would break the script, so never allow it
    $quotedSecret = @($items | Where-Object { $_.Type -eq "secret" -and $_.Value -match "'" })
    if ($quotedSecret.Count) {
        Write-Log ("Rollout blocked: {0} can't contain a single quote ('). Change it and roll out again." -f (($quotedSecret | ForEach-Object Label) -join ', '))
        return
    }
    if ((Test-Values) -gt 0) {
        $answer = [System.Windows.MessageBox]::Show("Some values are missing or invalid. Roll out anyway?`n`nPlaceholders without a value are left as {{...}} in the scripts.",
            "1. ALF Lab Builder - Planning Console", "YesNo", "Warning")
        if ($answer -ne "Yes") { Write-Log "Roll out cancelled."; return }
    }
    Save-Values

    $tpl = $ui.txtTemplates.Text
    $out = $ui.txtRollout.Text
    if (-not (Test-Path $tpl)) { Write-Log "Template folder not found: $tpl"; return }
    if ((Resolve-Path $tpl).Path -eq [IO.Path]::GetFullPath($out)) { Write-Log "The rollout folder can't be the same as the template folder."; return }
    #Never mix scripts from another release into this release's rollout
    $stale = @(Get-ALFStaleTemplateFiles $tpl $ALFVersion)
    if ($stale.Count) {
        $fix = if ((Get-ALFFullFolderPath $tpl) -eq (Get-ALFFullFolderPath $PSScriptRoot)) { "Replace them with the files from ALF Lab Builder $ALFVersion" }
               else { "Set the Template folder to this Planning Console's folder ($PSScriptRoot)" }
        Write-Log ("Rollout blocked: {0} file(s) in {1} are from version {2}, but this Planning Console is version {3} (for example {4}). {5}, then roll out again." -f
            $stale.Count, $tpl, ((@($stale.Version) | Sort-Object -Unique) -join ', '), $ALFVersion, $stale[0].Name, $fix)
        return
    }
    New-Item -Path $out -ItemType Directory -Force | Out-Null

    #Lookup table: key -> value
    $map = @{}
    foreach ($i in $items) {
        if ($i.Type -in @("reminder", "info", "command", "cli")) { continue }
        #Optional values may be blank on purpose - the script then uses its own default
        if ($i.Type -eq "optional") { $map[$i.Key] = ([string]$i.Value).Trim() }
        elseif (-not [string]::IsNullOrWhiteSpace($i.Value)) { $map[$i.Key] = $i.Value }
    }
    #The sizing option is not a table row; ALFGuestSizing.ps1 passes it to the VM-creation checks.
    $map['SizingMode'] = Get-ALFSizingMode $script:SizingMode

    $files = @(Get-ALFRolloutTemplateFiles $tpl)
    $pattern = '\{\{([A-Za-z0-9_]+)\}\}'
    $unknown = @{}
    Write-Log "Rolling out $($files.Count) scripts from $tpl to $out"

    foreach ($f in $files) {
        $text  = Get-Content -Path $f.FullName -Raw
        if (-not (Get-ALFTemplateVersion $text)) { Write-Log ("  WARNING: {0} has no version stamp - it may be from an older release" -f $f.Name) }
        #Replace each {{Key}} with its value; leave unknown/empty ones as they are
        $new = [regex]::Replace($text, $pattern, {
            param($m)
            $k = $m.Groups[1].Value
            if ($map.ContainsKey($k)) { $map[$k] }
            else { $unknown[$k] = $true; $m.Value }
        })
        $count = @([regex]::Matches($text, $pattern) | Where-Object { $map.ContainsKey($_.Groups[1].Value) }).Count
        if ($f.Extension -eq ".cmd" -and $new -match '[^\x00-\x7F]') {
            Write-Log "Rollout failed: $($f.Name) contains non-ASCII text. CMD launchers must use ASCII."
            return
        }
        $encoding = if ($f.Extension -eq ".cmd") { "ASCII" } else { "UTF8" }
        Set-Content -Path (Join-Path $out $f.Name) -Value $new -Encoding $encoding -NoNewline
        if ($count) { Write-Log ("  {0,-38} {1} value(s) filled in" -f $f.Name, $count) }
        else        { Write-Log ("  {0,-38} copied (no placeholders)" -f $f.Name) }
    }

    if ($unknown.Count) {
        Write-Log "WARNING: these placeholders have no value and were left as-is: $(($unknown.Keys | ForEach-Object { '{{' + $_ + '}}' }) -join ', ')"
    }
    Write-Log "Roll out complete. Copy everything in $out to C:\ISO on the host, then start Launch-ALFHostConsole.cmd there."
    Test-ALFRolloutImageLink $map['AzureLocalImageRelease']
}

#After roll-out: says whether Microsoft has published the chosen release's ISO, so an unpublished one is caught
#here rather than on the host. The host checks the link again before it downloads.
function Test-ALFRolloutImageLink([string]$Release) {
    if ($Release -notmatch '^[0-9]{4}$') { return }
    $window.Cursor = [System.Windows.Input.Cursors]::Wait
    try { $link = Test-ALFAzureLocalIsoLink "https://aka.ms/hcireleaseimage/$Release" $Release 10 1 }
    finally { $window.Cursor = $null }
    switch ($link.State) {
        'Iso'    { Write-Log $link.Message }
        'NotIso' { Write-Log "WARNING: $($link.Message)" }
        default  { Write-Log "Couldn't check the Azure Local $Release image link from this PC - the host checks it again before downloading." }
    }
}

function Select-Folder([string]$Start) {
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    if ($Start -and (Test-Path $Start)) { $dlg.SelectedPath = $Start }
    if ($dlg.ShowDialog() -eq "OK") { return $dlg.SelectedPath }
    return $null
}


function Start-AzurePrep([string]$Step) {
    if (-not (Set-ClusterIdentifier)) { return }
    #Fills in Azure-Prep.ps1 with the current values and runs it in a new PowerShell window,
    #so sign-in prompts and long-running az commands don't freeze the Lab Builder.
    if (-not (Get-Command az -ErrorAction SilentlyContinue)) {
        Write-Log "The Azure CLI isn't installed on this PC. Install it:  winget install -e --id Microsoft.AzureCLI  - then restart the Lab Builder."
        return
    }
    Test-Values -Quiet | Out-Null
    $needed = @("TenantId", "SubscriptionId", "ArcRegion", "HostResourceGroup", "ClusterResourceGroup")
    #The host VM resource group is not used (Not applicable) for an on-premises Super Host
    $bad = @($items | Where-Object { $needed -contains $_.Key -and $_.Status -notin 'OK', 'Not applicable' })
    if ($bad.Count) {
        Write-Log "Fix these values first: $(($bad.Label) -join ', ')"
        return
    }
    $tplFile = Join-Path $ui.txtTemplates.Text "Azure-Prep.ps1"
    if (-not (Test-Path $tplFile)) { Write-Log "Azure-Prep.ps1 not found in $($ui.txtTemplates.Text)"; return }

    Save-Values
    New-Item -Path $ui.txtRollout.Text -ItemType Directory -Force | Out-Null
    $out = Join-Path $ui.txtRollout.Text "Azure-Prep.ps1"
    Set-Content -Path $out -Value (Expand-LabTemplate (Get-Content $tplFile -Raw)) -Encoding UTF8
    Start-Process powershell.exe -ArgumentList "-NoExit -NoProfile -ExecutionPolicy Bypass -File `"$out`" -Step $Step"
    $rg = ($items | Where-Object Key -eq "ClusterResourceGroup").Value
    Write-Log "Azure step '$Step' started in a new PowerShell window ($rg). Sign in there if asked."
}


function Export-Shareable {
    if (-not (Set-ClusterIdentifier)) { return }
    #Writes a copy of the values that's safe to share: private values (marked "Private": true,
    #e.g. tenant and subscription IDs) are emptied and the folder paths are removed.
    Save-Values
    $doc = Get-Content $ValuesFile -Raw | ConvertFrom-Json
    $cleared = @()
    foreach ($v in @($doc.Values)) {
        if ($v.Private) { $v.Value = ""; $cleared += $v.Label }
    }
    $doc.Settings.TemplateFolder = ""
    $doc.Settings.RolloutFolder  = ""
    New-Item -Path $ui.txtRollout.Text -ItemType Directory -Force | Out-Null
    $out = Join-Path $ui.txtRollout.Text "LabValues.shareable.json"
    Set-Content -Path $out -Value ($doc | ConvertTo-Json -Depth 6) -Encoding UTF8
    Write-Log "Saved a shareable copy: $out"
    Write-Log "  Emptied: $($cleared -join ', '); folder paths removed."
    Write-Log "  Check it before sharing - names like resource groups and cluster names are kept."
}


#========== EVENTS ==========
$ui.btnAzRG.Add_Click({     Start-AzurePrep "ResourceGroups" })
$ui.btnAzRoles.Add_Click({  Start-AzurePrep "Roles" })
$ui.btnAzPolicy.Add_Click({ Start-AzurePrep "Policy" })
$ui.btnAzProviders.Add_Click({ Start-AzurePrep "Providers" })
$ui.btnAzAll.Add_Click({    Start-AzurePrep "All" })

$ui.txtIdentifier.Add_TextChanged({ Set-ClusterIdentifier -Quiet | Out-Null })
$ui.btnApplyIdentifier.Add_Click({
    if (Set-ClusterIdentifier -Apply) { Test-Values -Quiet | Out-Null }
})
$ui.btnModeFasttrack.Add_Click({ Select-SizingMode 'Fasttrack' })
$ui.btnModeStarter.Add_Click({   Select-SizingMode 'Starter' })
$ui.btnModeCrazy.Add_Click({     Select-SizingMode 'Crazy' })
$ui.btnModeFasttrack.ContextMenu = New-SizingPresetMenu 'Fasttrack'
$ui.btnModeStarter.ContextMenu   = New-SizingPresetMenu 'Starter'

#Keep the command rows up to date as values are edited
$window.AddHandler([System.Windows.Controls.Button]::ClickEvent, [System.Windows.RoutedEventHandler]{
    param($sender, $e)
    if ($e.OriginalSource -is [System.Windows.Controls.Button] -and $e.OriginalSource.Name -eq 'btnHostSizes') { Refresh-HostSizes; Update-Details; $e.Handled = $true }
})
#Super Host type option buttons (every row's template holds a hidden pair, so check the row). The grid holds back
#a cell binding until the row is committed, so the clicked button sets the value itself.
$window.AddHandler([System.Windows.Controls.Primitives.ToggleButton]::CheckedEvent, [System.Windows.RoutedEventHandler]{
    param($sender, $e)
    $source = $e.OriginalSource
    if ($source -is [System.Windows.Controls.RadioButton] -and $source.DataContext -and $source.DataContext.Key -eq 'SuperHostType') {
        $chosen = if ($source.Name -eq 'rbHostOnPremises') { 'OnPremises' } else { 'AzureVM' }
        if ([string]$source.DataContext.Value -cne $chosen) { $source.DataContext.Value = $chosen }
        $window.Dispatcher.BeginInvoke([action]{ Update-SuperHostType }) | Out-Null
    }
})
$window.AddHandler([System.Windows.Controls.Primitives.Selector]::SelectionChangedEvent, [System.Windows.Controls.SelectionChangedEventHandler]{
    param($sender, $e)
    if ($e.OriginalSource -is [System.Windows.Controls.ComboBox] -and $e.OriginalSource.Name -eq 'cmbHostSize') {
        $window.Dispatcher.BeginInvoke([action]{ Set-GuidedHostSize; Update-HostSizingStatus | Out-Null; Update-LabSizingStatus | Out-Null; Update-Commands; Update-Details }) | Out-Null
    }
    elseif ($e.OriginalSource -is [System.Windows.Controls.ComboBox] -and $e.OriginalSource.Name -in 'cmbImageRelease', 'cmbNodeCount', 'cmbTargetVersion') {
        $window.Dispatcher.BeginInvoke([action]{ Test-Values -Quiet | Out-Null; Update-Details }) | Out-Null
    }
})
$ui.grid.Add_CellEditEnding({ $window.Dispatcher.BeginInvoke([action]{ Update-HostSizingStatus | Out-Null; Update-LabSizingStatus | Out-Null; Update-Commands; Update-Details }) | Out-Null })

function Update-Details {
    $i = $ui.grid.SelectedItem
    if ($i) {
        $ui.dLabel.Text       = $i.Label
        $ui.dDescription.Text = $i.Description
        if ($i.Type -in "reminder", "secret") { $ui.dDescription.Text += "`r`n`r`nChoosing and remembering passwords is your responsibility." }
        if ($i.Type -eq "secret") { $ui.dDescription.Text += "`r`n`r`nWARNING: this password is saved in PLAIN TEXT in LabValues.json and in the rolled-out scripts. The security of those files is your responsibility." }
        $ui.dExample.Text     = $i.Example
        $ui.dHint.Text        = if ($i.Hint) { $i.Hint } else { "(none)" }
        $ui.dUsedIn.Text      = $i.UsedIn
        $ui.dToken.Text       = $i.Token
    }
}

$ui.grid.Add_SelectionChanged({ Update-Commands; Update-Details })

#Reminder rows (passwords) can't be edited - passwords are never typed into or saved by the Lab Builder
$script:SecretWarned = $false
$ui.grid.Add_BeginningEdit({
    param($sender, $e)
    #The Super Host type is chosen with its option buttons, not typed
    if ($e.Row.Item.Key -eq 'SuperHostType') { $e.Cancel = $true; return }
    if ($e.Row.Item.NotApplicable) {
        $e.Cancel = $true
        Write-Log "$($e.Row.Item.Label) is only used for an Azure VM Super Host. Choose Azure VM in Super Host type (section 2) to use it."
        return
    }
    if ($e.Row.Item.Locked) {
        $e.Cancel = $true
        if ($script:SizingMode) { Write-Log "$($e.Row.Item.Label) is locked by $(Get-SizingModeTitle 'Fasttrack'). Choose Azure Local starter template or Let's get crazy!! to change it." }
        else { Write-Log "$($e.Row.Item.Label) is locked until you choose a sizing option at the top. Choose Azure Local starter template or Let's get crazy!! to change it." }
        return
    }
    if ($e.Row.Item.Type -eq "secret" -and -not $script:SecretWarned) {
        $script:SecretWarned = $true
        [System.Windows.MessageBox]::Show(
            "This password will be saved in PLAIN TEXT in LabValues.json and written into the rolled-out scripts.`n`n" +
            "The security of the JSON file (and the rolled-out scripts) is your responsibility.`n" +
            "Don't share them, and use 'Export for sharing' when you hand the values to someone else.`n`n" +
            "Leave it empty if you'd rather type the password on each node when the script asks.",
            "Planning Console - password stored in plain text", "OK", "Warning") | Out-Null
    }
    if ($e.Row.Item.Type -eq "cli") {
        if ($e.Row.Item.Key -eq 'CliCreateHostVM') {
            if ((Test-OnPremisesPlan) -or ($items | Where-Object Key -eq 'HostVMSize').Value -eq 'Custom (on-premises)') {
                $e.Cancel = $true
                Write-Log 'Azure host creation is not applicable to an on-premises Super Host. Use your existing SuperHost and skip script 00.'
                return
            }
            if (-not (Update-HostSizingStatus)) { $e.Cancel = $true; Write-Log ('Cannot copy host command: ' + ($items | Where-Object Key -eq 'HostAvailableVcpus').Hint); return }
            if (-not (Update-LabSizingStatus)) { $e.Cancel = $true; Write-Log ('Cannot copy host command: ' + $script:SizingSummaryText); return }
            Write-HostSizingWarning
            Write-LabSizingWarning
        }
        #Double-click (or F2) = copy the one-line command to the clipboard
        $e.Cancel = $true
        if (-not (Set-ClusterIdentifier)) { return }
        $ui.grid.CommitEdit([System.Windows.Controls.DataGridEditingUnit]::Row, $true) | Out-Null
        Update-Commands
        [System.Windows.Clipboard]::SetText($e.Row.Item.Value)
        Write-Log "Copied - paste into PowerShell (after az login) or Azure Cloud Shell:"
        Write-Log "  $($e.Row.Item.Value)"
        return
    }
    if ($e.Row.Item.Type -eq "command") {
        #Double-click (or F2) a command row = create the filled-in text file and open it
        $e.Cancel = $true
        if (-not (Set-ClusterIdentifier)) { return }
        $ui.grid.CommitEdit([System.Windows.Controls.DataGridEditingUnit]::Row, $true) | Out-Null
        Update-Commands
        $item = $e.Row.Item
        if (-not $item.Example) { Write-Log "Template $($item.Command) not found in $($ui.txtTemplates.Text)"; return }
        if ($item.Example -match "<[A-Za-z][A-Za-z0-9_]+>") { Write-Log "Some values are empty - look for <...> in the file." }
        New-Item -Path $ui.txtRollout.Text -ItemType Directory -Force | Out-Null
        $out = Get-CommandFilePath $item
        Set-Content -Path $out -Value $item.Example -Encoding UTF8
        Write-Log "Created $out - opening it in Notepad. Paste one step at a time into PowerShell or Cloud Shell."
        Start-Process notepad.exe $out
    }
    elseif ($e.Row.Item.Type -eq "info") {
        $e.Cancel = $true
        Write-Log "$($e.Row.Item.Label) is built in and can't be changed."
    }
    elseif ($e.Row.Item.Type -eq "reminder") {
        $e.Cancel = $true
        Write-Log "Passwords aren't recorded here. $($e.Row.Item.Label): you set it when prompted - $($e.Row.Item.Hint)."
        Write-Log "Choosing and remembering passwords is your responsibility."
    }
})

$ui.btnSave.Add_Click({ Save-Values; Test-Values -Quiet | Out-Null })
$ui.btnReload.Add_Click({ Load-Values })
$ui.btnCheck.Add_Click({ Test-Values | Out-Null })
$ui.btnRollout.Add_Click({ Invoke-Rollout })
$ui.btnShare.Add_Click({ Export-Shareable })
$ui.btnOpen.Add_Click({
    if (Test-Path $ui.txtRollout.Text) { Start-Process explorer.exe $ui.txtRollout.Text }
    else { Write-Log "Rollout folder doesn't exist yet - use 'Roll out scripts' first." }
})
$ui.btnBrowseTemplates.Add_Click({ $p = Select-Folder $ui.txtTemplates.Text; if ($p) { $ui.txtTemplates.Text = $p } })
$ui.btnBrowseRollout.Add_Click({   $p = Select-Folder $ui.txtRollout.Text;   if ($p) { $ui.txtRollout.Text = $p } })

#Ask to save on close if anything changed
$window.Add_Closing({
    param($sender, $e)
    $ui.grid.CommitEdit([System.Windows.Controls.DataGridEditingUnit]::Row, $true) | Out-Null
    if ((Get-CurrentJson) -ne $script:Snapshot) {
        $answer = [System.Windows.MessageBox]::Show("Save your changes before closing?", "1. ALF Lab Builder - Planning Console", "YesNoCancel", "Question")
        if ($answer -eq "Yes") {
            if (-not (Set-ClusterIdentifier)) { $e.Cancel = $true; return }
            Save-Values
        }
        if ($answer -eq "Cancel") { $e.Cancel = $true }
    }
})


#========== START ==========
#Opens at 1425 x 1030. On a smaller screen, shrink to fit the screen (minus the taskbar).
$work = [System.Windows.SystemParameters]::WorkArea
if ($window.Width  -gt $work.Width)  { $window.Width  = $work.Width }
if ($window.Height -gt $work.Height) { $window.Height = $work.Height }

Load-Values
$window.ShowDialog() | Out-Null
