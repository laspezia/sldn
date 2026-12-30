//----------------------------------------------------------------------------------------------------------------------
// АБВГД - проверка кодировки
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
// использование:
// uses z.u.env, IniFiles;
// Ini := TIniFile.Create(TzEnv.LocalIniFile);
//----------------------------------------------------------------------------------------------------------------------
unit z.u.env;
//----------------------------------------------------------------------------------------------------------------------
interface
//----------------------------------------------------------------------------------------------------------------------
uses
	System.SysUtils, 
	System.IOUtils;
//----------------------------------------------------------------------------------------------------------------------
type TzEnv = class
strict private
	class var FExeName        : string;
	class var FExeFolder      : string;
	class var FExeBaseName    : string;
	class var FLocalIniPath   : string;
	class var FLocalIniFile   : string;
	class var FAppDataIniPath : string;
	class var FAppDataIniFile : string;
	class var FLogFolder      : string;
	class var FDumpFolder     : string;
	class constructor Create;
	class function  EnsureDir(const _Path:string):string; static;
public
	class property ExeName        : string read FExeName;         // C:\App\MyApp.exe
	class property ExeFolder      : string read FExeFolder;       // C:\App\
	class property ExeBaseName    : string read FExeBaseName;     // MyApp
	class property LocalIniPath   : string read FLocalIniPath;    // C:\App\INI\             (created on demand)
	class property LocalIniFile   : string read FLocalIniFile;    // C:\App\INI\MyApp.ini
	class property AppDataIniPath : string read FAppDataIniPath;  // %APPDATA%\NebbioloSoftLab\  (created on demand)
	class property AppDataIniFile : string read FAppDataIniFile;  // %APPDATA%\NebbioloSoftLab\MyApp.ini
	class property LogFolder      : string read FLogFolder;       // C:\App\Logs\MyApp\      (created on demand)
	class property DumpFolder     : string read FDumpFolder;      // C:\App\Dump\MyApp\      (created on demand)
//NEW: 2026-09-23  ГЛАВНЫЙ INI ПРОГРАММЫ: локальный (C:\App\INI\MyApp.ini), если он есть, иначе в %APPDATA%.
//   Узлы и службы (bld, mng) держат ini рядом с exe, и в консоли, и службой - настройки и ключи у них
//   одни, как бы их ни запустили. Пользовательские программы (nebb) локального ini не имеют и живут
//   в %APPDATA%, как жили. По доступу к %APPDATA% службу не отличить: у LocalSystem свой профиль
//   (C:\Windows\System32\config\systemprofile\AppData\Roaming), и доступ к нему у неё полный.
	class function MainIniFile: string; static;
end;
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
implementation
//----------------------------------------------------------------------------------------------------------------------
class function TzEnv.EnsureDir(const _Path:string):string;
begin
	Result := _Path;
	if not TDirectory.Exists(_Path) then TDirectory.CreateDirectory(_Path);
end;                         
//----------------------------------------------------------------------------------------------------------------------
class constructor TzEnv.Create;
begin
	FExeName        := ParamStr(0);
	FExeFolder      := ExtractFilePath(FExeName);
	FExeBaseName    := TPath.GetFileNameWithoutExtension(FExeName);
	FLocalIniPath   := EnsureDir(TPath.Combine(FExeFolder, 'INI\'));
	FLocalIniFile   := TPath.Combine(FLocalIniPath, FExeBaseName+'.ini');
	FAppDataIniPath := EnsureDir(TPath.Combine(TPath.GetHomePath, 'NebbioloSoftLab'));
	FAppDataIniFile := TPath.Combine(FAppDataIniPath, FExeBaseName+'.ini');
	FLogFolder      := EnsureDir(TPath.Combine(FExeFolder, 'Logs\'+FExeBaseName+'\'));
	FDumpFolder     := EnsureDir(TPath.Combine(FExeFolder, 'Dump\'+FExeBaseName+'\'));
end;
//----------------------------------------------------------------------------------------------------------------------
class function TzEnv.MainIniFile: string;
// Смотрим на каждом вызове, а не один раз при старте: файл мог появиться после запуска.
begin
	if TFile.Exists(FLocalIniFile) then Result := FLocalIniFile else Result := FAppDataIniFile;
end;
//----------------------------------------------------------------------------------------------------------------------
end.
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
