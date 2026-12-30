# Собирает oracle — программу на коде C++-узла, которая отвечает на вопросы soldotest. Нужна только чтобы снять новый эталон ответов.
# Код берётся из git C++-проекта (сам проект не трогаем), всё остальное — на T:. -Asan — со сторожем памяти, для oracle ringct.
param([string]$Commit = '3de6e75', [switch]$Asan)
$ErrorActionPreference = 'Continue'   # cmake пишет предупреждения в поток ошибок, для PowerShell это был бы конец
$work = 'T:\SoldoD\cpp'
$src = "$work\$Commit"
$build = if ($Asan) { "$work\build-$Commit-asan" } else { "$work\build-$Commit" }
$vs = 'C:\Program Files\Microsoft Visual Studio\18\Community'
$cmake = "$vs\Common7\IDE\CommonExtensions\Microsoft\CMake\CMake\bin\cmake.exe"
if (-not (Test-Path "$src\CMakeLists.txt")) {
	New-Item -ItemType Directory -Force $src | Out-Null
	& git -C Z:\DEV\Soldo archive --format=tar -o "$work\src.tar" $Commit
	& "$env:SystemRoot\System32\tar.exe" -xf "$work\src.tar" -C $src
}
Get-ChildItem "$src\tests\check_*.cpp" | Remove-Item
Copy-Item "$PSScriptRoot\oracle.cpp" "$src\tests\check_oracle.cpp" -Force
$flags = if ($Asan) { @('-DCMAKE_CXX_FLAGS=/EHsc /fsanitize=address', '-DCMAKE_C_FLAGS=/fsanitize=address') } else { @() }
& $cmake -S $src -B $build -G 'Visual Studio 18 2026' -A x64 -DSOLDO_WALLETS=OFF @flags | Select-Object -Last 3
& $cmake --build $build --config Release --target check_oracle -- '-m:3' '-v:m' '-nologo' | Select-String 'error|check_oracle' | Select-Object -Last 12
Get-ChildItem $build -Recurse -Filter check_oracle.exe | ForEach-Object { $_.FullName }
