$files = Get-ChildItem -Path contracts -Filter "*.clar"
foreach ($file in $files) {
    $text = [IO.File]::ReadAllText($file.FullName)
    $text = $text.Replace("`r`n", "`n")
    [IO.File]::WriteAllText($file.FullName, $text)
}
