# Android subset of lib/scripts/patch.ps1. Use a project-local SDK and cache,
# keep the source patches untouched and do not reset any Git working tree.
[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$local = Join-Path $root '.local'
$sdk = Join-Path $local 'flutter'
$pub = Join-Path $local 'pub'
$config = Join-Path $root '.dart_tool/package_config.json'
if (!(Test-Path -LiteralPath "$sdk/bin/cache/dart-sdk") -or !(Test-Path -LiteralPath $config)) {
    throw 'Install .local/flutter and run flutter pub get with the project-local PUB_CACHE first.'
}
$packages = (Get-Content -LiteralPath $config -Raw -Encoding UTF8 | ConvertFrom-Json).packages
function Get-PowerUiPackage([string]$name) {
    $uri = [uri]($packages | Where-Object { $_.name -eq $name }).rootUri
    if (!$uri.IsFile -or !$uri.LocalPath.StartsWith("$pub\", [StringComparison]::OrdinalIgnoreCase)) {
        throw "Expected $name inside .local/pub"
    }
    return $uri.LocalPath
}
function Apply-PowerPatchList([string]$location, [string]$prefix, [string[]]$list) {
    $relative = $location.Substring($root.Length + 1).Replace('\','/')
    $arguments = @('-C',$root,'apply',"--directory=$relative",'--whitespace=nowarn')
    if ($location -eq $sdk) { $arguments = @('-C',$sdk,'apply','--whitespace=nowarn') }
    $staging = Join-Path $local "android-patches/$prefix"
    New-Item -ItemType Directory -Force -Path $staging | Out-Null
    foreach ($name in $list) {
        $source = Join-Path $root "lib/scripts/$prefix/$name.patch"
        $patch = Join-Path $staging "$name.patch"
        $content = [IO.File]::ReadAllText($source).Replace("`r`n","`n")
        [IO.File]::WriteAllText($patch,$content)
        $check = & { $ErrorActionPreference = 'Continue'; git @arguments --check $patch 2>&1 }
        if ($LASTEXITCODE -eq 0) {
            git @arguments $patch
            if ($LASTEXITCODE -ne 0) { throw "Could not apply $source" }
        } else {
            $reverse = & { $ErrorActionPreference = 'Continue'; git @arguments --check --reverse $patch 2>&1 }
            if ($LASTEXITCODE -ne 0) { throw "Incompatible $source $check $reverse" }
        }
    }
    Write-Output "$relative : $($list.Count) patches"
}
Apply-PowerPatchList $sdk '' @(
    'modal_barrier','text_selection','mouse_cursor','image_anim','layout_builder',
    'navigation_drawer','popup_menu','fab','null_safety_for_selectable_region',
    'selectable_region','editable_text','text_field','scroll_position','scrollable',
    'scrollable_gesture','draggable_scrollable_sheet','scaffold','text','text_painter',
    'sliver','double_tap_gesture','media_query','hero','sliver_list',
    'sliver_persistent_header','bottom_sheet_android','scroll_view','navigator'
)
Apply-PowerPatchList (Get-PowerUiPackage 'material_ui') 'material' @(
    'modal_barrier_material','navigation_drawer','popup_menu','fab','text_field','scaffold',
    'tabs','hero_controller','app_bar','flexible_space_bar','bottom_sheet_android'
)
Apply-PowerPatchList (Get-PowerUiPackage 'cupertino_ui') 'cupertino' @('nav_bar')
