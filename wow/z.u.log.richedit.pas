//----------------------------------------------------------------------------------------------------------------------
// АБВГД - проверка кодировки
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
unit z.u.log.richedit;
//----------------------------------------------------------------------------------------------------------------------
interface
//----------------------------------------------------------------------------------------------------------------------
uses
	Winapi.Windows,
	Winapi.Messages,
	Winapi.RichEdit,
	System.SysUtils,
	System.Math,
	Vcl.Graphics,
	Vcl.ComCtrls;
//----------------------------------------------------------------------------------------------------------------------
type TOutputLevel=(oLNone,olCmd,olOk,olErr,olInfo,olDebug,olTrace);
//----------------------------------------------------------------------------------------------------------------------
type TZRichEditLog=class
private
	FCmdConsole:TRichEdit;
	FDbgConsole:TRichEdit;

    FLogLevel:TOutputLevel;
    
	function TargetDebugConsole:TRichEdit;

	procedure TrimLog(_RE:TRichEdit);
	procedure AddLog(_RE:TRichEdit;const _Msg:string;_Color:TColor);

public
	constructor Create(_Cmd,_Dbg:TRichEdit);

	procedure StrPrn(_Sender:TObject;const _Str:string;_Level:TOutputLevel);
	procedure StrOut(const _Str:string;_Level:TOutputLevel);

	procedure Command(const _Msg:string);
	procedure Success(const _Msg:string);
	procedure Error(const _Msg:string);

	procedure Info(const _Msg:string);
	procedure Debug(const _Msg:string);
	procedure Trace(const _Msg:string);

	property CmdConsole:TRichEdit read FCmdConsole;
	property DbgConsole:TRichEdit read FDbgConsole;
    property LogLevel:TOutputLevel read FLogLevel write FLogLevel;
end;
//----------------------------------------------------------------------------------------------------------------------
const
  MAX_LOG_LINES   = 10000;
  PURGE_LOG_LINES = 100;
//----------------------------------------------------------------------------------------------------------------------
const
	zclAliceBlue              = TColor($00FFF8F0); // #F0F8FF
	zclAntiqueWhite           = TColor($00FAEBD7); // #FAEBD7
	zclAqua                   = TColor($0000FFFF); // #00FFFF
	zclAquamarine             = TColor($007FFFD4); // #7FFFD4
	zclAzure                  = TColor($00F0FFFF); // #F0FFFF

	zclBeige                  = TColor($00F5F5DC); // #F5F5DC
	zclBisque                 = TColor($00FFE4C4); // #FFE4C4
	zclBlack                  = TColor($00000000); // #000000
	zclBlanchedAlmond         = TColor($00FFEBCD); // #FFEBCD

	zclBlue                   = TColor($000000FF); // #0000FF
	zclBlueViolet             = TColor($008A2BE2); // #8A2BE2
	zclBrown                  = TColor($00A52A2A); // #A52A2A
	zclBurlyWood              = TColor($00DEB887); // #DEB887
	zclCadetBlue              = TColor($005F9EA0); // #5F9EA0

	zclChartreuse             = TColor($007FFF00); // #7FFF00
	zclChocolate              = TColor($00D2691E); // #D2691E
	zclCoral                  = TColor($00FF7F50); // #FF7F50
	zclCornflowerBlue         = TColor($006495ED); // #6495ED
	zclCornsilk               = TColor($00FFF8DC); // #FFF8DC

	zclCrimson                = TColor($00DC143C); // #DC143C

	zclDarkBlue               = TColor($0000008B); // #00008B
	zclDarkCyan               = TColor($00008B8B); // #008B8B
	zclDarkGoldenrod          = TColor($00B8860B); // #B8860B
	zclDarkGray               = TColor($00A9A9A9); // #A9A9A9
	zclDarkGreen              = TColor($00006400); // #006400
	zclDarkKhaki              = TColor($00BDB76B); // #BDB76B
	zclDarkMagenta            = TColor($008B008B); // #8B008B
	zclDarkOliveGreen         = TColor($00556B2F); // #556B2F
	zclDarkOrange             = TColor($00FF8C00); // #FF8C00
	zclDarkOrchid             = TColor($009932CC); // #9932CC
	zclDarkRed                = TColor($008B0000); // #8B0000
	zclDarkSalmon             = TColor($00E9967A); // #E9967A
	zclDarkSeaGreen           = TColor($008FBC8F); // #8FBC8F
	zclDarkSlateBlue          = TColor($00483D8B); // #483D8B
	zclDarkSlateGray          = TColor($002F4F4F); // #2F4F4F
	zclDarkTurquoise          = TColor($0000CED1); // #00CED1
	zclDarkViolet             = TColor($009400D3); // #9400D3

	zclDeepPink               = TColor($00FF1493); // #FF1493
	zclDeepSkyBlue            = TColor($0000BFFF); // #00BFFF
	zclDimGray                = TColor($00696969); // #696969
	zclDodgerBlue             = TColor($001E90FF); // #1E90FF

	zclFireBrick              = TColor($00B22222); // #B22222
	zclFloralWhite            = TColor($00FFFAF0); // #FFFAF0
	zclForestGreen            = TColor($00228B22); // #228B22
	zclFuchsia                = TColor($00FF00FF); // #FF00FF

	zclGhostWhite             = TColor($00F8F8FF); // #F8F8FF
	zclGold                   = TColor($00FFD700); // #FFD700
	zclGoldenrod              = TColor($00DAA520); // #DAA520
	zclGray                   = TColor($00808080); // #808080
	zclGreen                  = TColor($00008000); // #008000

	zclGreenYellow            = TColor($00ADFF2F); // #ADFF2F
	zclHoneyDew               = TColor($00F0FFF0); // #F0FFF0
	zclHotPink                = TColor($00FF69B4); // #FF69B4
	zclIndianRed              = TColor($00CD5C5C); // #CD5C5C
	zclIndigo                 = TColor($004B0082); // #4B0082

	zclIvory                  = TColor($00FFFFF0); // #FFFFF0
	zclKhaki                  = TColor($00F0E68C); // #F0E68C
	zclLavender               = TColor($00E6E6FA); // #E6E6FA
	zclLavenderBlush          = TColor($00FFF0F5); // #FFF0F5
	zclLawnGreen              = TColor($007CFC00); // #7CFC00

	zclLemonChiffon           = TColor($00FFFACD); // #FFFACD
	zclLightBlue              = TColor($00ADD8E6); // #ADD8E6
	zclLightCoral             = TColor($00F08080); // #F08080
	zclLightCyan              = TColor($00E0FFFF); // #E0FFFF
	zclLightGoldenrodYellow   = TColor($00FAFAD2); // #FAFAD2

	zclLightGreen             = TColor($0090EE90); // #90EE90
	zclLightGray              = TColor($00D3D3D3); // #D3D3D3
	zclLightPink              = TColor($00FFB6C1); // #FFB6C1
	zclLightSalmon            = TColor($00FFA07A); // #FFA07A
	zclLightSeaGreen          = TColor($0020B2AA); // #20B2AA

	zclLightSkyBlue           = TColor($0087CEFA); // #87CEFA
	zclLightSlateGray         = TColor($00778899); // #778899
	zclLightSteelBlue         = TColor($00B0C4DE); // #B0C4DE
	zclLightYellow            = TColor($00FFFFE0); // #FFFFE0

	zclLime                   = TColor($0000FF00); // #00FF00
	zclLimeGreen              = TColor($0032CD32); // #32CD32
	zclLinen                  = TColor($00FAF0E6); // #FAF0E6

	zclMagenta                = TColor($00FF00FF); // #FF00FF
	zclMaroon                 = TColor($00800000); // #800000
	zclMediumAquamarine       = TColor($0066CDAA); // #66CDAA
	zclMediumBlue             = TColor($000000CD); // #0000CD
	zclMediumOrchid           = TColor($00BA55D3); // #BA55D3

	zclMediumPurple           = TColor($009370DB); // #9370DB
	zclMediumSeaGreen         = TColor($003CB371); // #3CB371
	zclMediumSlateBlue        = TColor($007B68EE); // #7B68EE
	zclMediumSpringGreen      = TColor($0000FA9A); // #00FA9A
	zclMediumTurquoise        = TColor($0048D1CC); // #48D1CC

	zclMediumVioletRed        = TColor($00C71585); // #C71585
	zclMidnightBlue           = TColor($00191970); // #191970
	zclMintCream              = TColor($00F5FFF5); // #F5FFF5
	zclMistyRose              = TColor($00FFE4E1); // #FFE4E1
	zclMoccasin               = TColor($00FFE4B5); // #FFE4B5

	zclNavajoWhite            = TColor($00FFDEAD); // #FFDEAD
	zclNavy                   = TColor($00800000); // #000080
	zclOldLace                = TColor($00FDF5E6); // #FDF5E6
	zclOlive                  = TColor($00808000); // #808000
	zclOliveDrab              = TColor($006B8E23); // #6B8E23

	zclOrange                 = TColor($00FFA500); // #FFA500
	zclOrangeRed              = TColor($00FF4500); // #FF4500
	zclOrchid                 = TColor($00DA70D6); // #DA70D6
	zclPaleGoldenrod          = TColor($00EEE8AA); // #EEE8AA
	zclPaleGreen              = TColor($0098FB98); // #98FB98

	zclPaleTurquoise          = TColor($00AFEEEE); // #AFEEEE
	zclPaleVioletRed          = TColor($00DB7093); // #DB7093
	zclPapayaWhip             = TColor($00FFEFD5); // #FFEFD5
	zclPeachPuff              = TColor($00FFDAB9); // #FFDAB9
	zclPeru                   = TColor($00CD853F); // #CD853F

	zclPink                   = TColor($00FFC0CB); // #FFC0CB
	zclPlum                   = TColor($00DDA0DD); // #DDA0DD
	zclPowderBlue             = TColor($00B0E0E6); // #B0E0E6
	zclPurple                 = TColor($00800080); // #800080
	zclRed                    = TColor($00FF0000); // #FF0000

	zclRosyBrown              = TColor($00BC8F8F); // #BC8F8F
	zclRoyalBlue              = TColor($004169E1); // #4169E1
	zclSaddleBrown            = TColor($008B4513); // #8B4513
	zclSalmon                 = TColor($00FA8072); // #FA8072
	zclSandyBrown             = TColor($00F4A460); // #F4A460

	zclSeaGreen               = TColor($002E8B57); // #2E8B57
	zclSeaShell               = TColor($00FFF5EE); // #FFF5EE
	zclSienna                 = TColor($00A0522D); // #A0522D
	zclSilver                 = TColor($00C0C0C0); // #C0C0C0
	zclSkyBlue                = TColor($0087CEEB); // #87CEEB

	zclSlateBlue              = TColor($006A5ACD); // #6A5ACD
	zclSlateGray              = TColor($00708090); // #708090
	zclSnow                   = TColor($00FFFAFA); // #FFFAFA
	zclSpringGreen            = TColor($0000FF7F); // #00FF7F
	zclSteelBlue              = TColor($004682B4); // #4682B4

	zclTan                    = TColor($00D2B48C); // #D2B48C
	zclTeal                   = TColor($00808000); // #008080
	zclThistle                = TColor($00D8BFD8); // #D8BFD8
	zclTomato                 = TColor($00FF6347); // #FF6347
	zclTurquoise              = TColor($0040E0D0); // #40E0D0

	zclViolet                 = TColor($00EE82EE); // #EE82EE
	zclWheat                  = TColor($00F5DEB3); // #F5DEB3
	zclWhite                  = TColor($00FFFFFF); // #FFFFFF
	zclWhiteSmoke             = TColor($00F5F5F5); // #F5F5F5
	zclYellow                 = TColor($00FFFF00); // #FFFF00
	zclYellowGreen            = TColor($009ACD32); // #9ACD32
        
	zclMemoColor    = TColor($00191919);
	zclPanelColor   = TColor($00333333);
	zclLightBorder  = TColor($00474747);
	zclDarkBorder   = TColor($00202020);
    
    zclCommandColor = zclSalmon; // command

    zclInfoColor    = TColor($00D7B480); // #80B4D7  голубой (soft info)
    zclDebugColor   = TColor($00008CFF); // #FF8C00  оранжевый (debug / diagnostics)
    zclTraceColor   = TColor($00B47800); // #0078B4  современный синий (trace)

    zclSuccessColor = TColor($0064C864); // #64C864  зелёный (success)
    zclWarningColor = TColor($0080C8FF); // #FFC880  жёлто-оранжевый (warning)
    zclErrorColor   = TColor($008080FF); // #FF8080  красный (error)

	zclFatalColor   = TColor($00F0F0F0); // #F0F0F0  почти белый (fatal)
    zclExceptsColor = TColor($002828DC); // RGB(220,40,40)    // красный   
            
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
implementation
//----------------------------------------------------------------------------------------------------------------------
constructor TZRichEditLog.Create(_Cmd,_Dbg:TRichEdit);
begin
    inherited Create;
    
    FLogLevel:=olTrace;

    if _Cmd=nil then
    	raise Exception.Create('CmdConsole must not be nil');

    FCmdConsole:=_Cmd;
    FDbgConsole:=_Dbg;
end;
//----------------------------------------------------------------------------------------------------------------------
function TZRichEditLog.TargetDebugConsole:TRichEdit;
begin
  if Assigned(FDbgConsole)
    then Result:=FDbgConsole
    else Result:=FCmdConsole;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TZRichEditLog.TrimLog(_RE:TRichEdit);
var
  cut_pos:Integer;
begin
  if _RE.Lines.Count<=MAX_LOG_LINES then
    Exit;

  cut_pos:=SendMessage(_RE.Handle,EM_LINEINDEX,PURGE_LOG_LINES,0);

  if cut_pos<=0 then
    Exit;

  SendMessage(_RE.Handle,EM_SETSEL,0,cut_pos);
  SendMessage(_RE.Handle,EM_REPLACESEL,0,LPARAM(PChar('')));
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TZRichEditLog.AddLog(_RE:TRichEdit;const _Msg:string;_Color:TColor);
var
  cf:TCharFormat2;
  start_pos:Integer;
begin
  if _RE=nil then Exit;

  _RE.Lines.BeginUpdate;
  try
    TrimLog(_RE);

    start_pos:=GetWindowTextLength(_RE.Handle);

    SendMessage(_RE.Handle,EM_SETSEL,start_pos,start_pos);

    FillChar(cf,SizeOf(cf),0);
    cf.cbSize:=SizeOf(cf);
    cf.dwMask:=CFM_COLOR;
    cf.crTextColor:=ColorToRGB(_Color);

    SendMessage(_RE.Handle,EM_SETCHARFORMAT,SCF_SELECTION,LPARAM(@cf));

    SendMessage(_RE.Handle,EM_REPLACESEL,0,LPARAM(PChar(_Msg+sLineBreak)));

    SendMessage(_RE.Handle,EM_SCROLLCARET,0,0);
  finally
    _RE.Lines.EndUpdate;
  end;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TZRichEditLog.Command(const _Msg:string);
begin
  AddLog(FCmdConsole,_Msg,zclCommandColor);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TZRichEditLog.Success(const _Msg:string);
begin
  AddLog(FCmdConsole,_Msg,zclSuccessColor);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TZRichEditLog.Error(const _Msg:string);
begin
  AddLog(FCmdConsole,_Msg,zclErrorColor);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TZRichEditLog.Info(const _Msg:string);
begin
  AddLog(TargetDebugConsole,_Msg,zclInfoColor);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TZRichEditLog.Debug(const _Msg:string);
begin
  AddLog(TargetDebugConsole,_Msg,zclDebugColor);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TZRichEditLog.Trace(const _Msg:string);
begin
  AddLog(TargetDebugConsole,_Msg,zclTraceColor);
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TZRichEditLog.StrPrn(_Sender:TObject;const _Str:string;_Level:TOutputLevel);
begin
	if _Level>FLogLevel then exit;
    
    case _Level of
        olCmd  : Command(_Str);
        olOk   : Success(_Str);
        olErr  : Error(_Str);
        olInfo : Info(_Str);
        olDebug: Debug(_Str);
        olTrace: Trace(_Str);
    end;
end;
//----------------------------------------------------------------------------------------------------------------------
procedure TZRichEditLog.StrOut(const _Str:string;_Level:TOutputLevel);
begin
	if _Level>FLogLevel then exit;
    
    case _Level of
        olCmd  : Command(_Str);
        olOk   : Success(_Str);
        olErr  : Error(_Str);
        olInfo : Info(_Str);
        olDebug: Debug(_Str);
        olTrace: Trace(_Str);
    end;
end;
//----------------------------------------------------------------------------------------------------------------------
end.
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------
//----------------------------------------------------------------------------------------------------------------------