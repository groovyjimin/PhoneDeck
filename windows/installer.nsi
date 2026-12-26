; Built by scripts/build-windows.sh
Unicode true
!include LogicLib.nsh
!include FileFunc.nsh
!include MUI2.nsh
!include x64.nsh
!include WinVer.nsh
Name "PhoneDeck"
OutFile "${OUT}"
InstallDir "$PROGRAMFILES64\PhoneDeck"
RequestExecutionLevel admin
SetCompressor /SOLID lzma
VIProductVersion "${VERSION}.0"
VIAddVersionKey ProductName "PhoneDeck"
VIAddVersionKey FileDescription "PhoneDeck 설치"
VIAddVersionKey FileVersion "${VERSION}"
VIAddVersionKey LegalCopyright ""
!define MUI_ICON "App/PhoneDeck.ico"
!define MUI_UNICON "App/PhoneDeck.ico"
!define KEY "Software\Microsoft\Windows\CurrentVersion\Uninstall\PhoneDeck"
!define MUI_WELCOMEPAGE_TEXT "휴대폰을 이 PC의 버튼판으로 쓰는 앱이에요.$\r$\n$\r$\n통신이 암호화되지 않으니 집 공유기에서만 쓰세요. 설치할 때 같은 공유기에 있는 휴대폰만 연결할 수 있게 방화벽에 PhoneDeck을 등록해요."
!insertmacro MUI_PAGE_WELCOME
!insertmacro MUI_PAGE_INSTFILES
!define MUI_FINISHPAGE_RUN
!define MUI_FINISHPAGE_RUN_TEXT "PhoneDeck 열기"
!define MUI_FINISHPAGE_RUN_FUNCTION Launch
!insertmacro MUI_PAGE_FINISH
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_LANGUAGE "Korean"

; Through Explorer, so that the app does not run as administrator.
Function Launch
  Exec '"$WINDIR\explorer.exe" "$INSTDIR\PhoneDeck.exe"'
FunctionEnd

Function .onInit
  ${IfNot} ${RunningX64}
  ${OrIfNot} ${AtLeastWin10}
    MessageBox MB_ICONSTOP "64비트 Windows 10 이상이 필요해요." /SD IDOK
    Abort
  ${EndIf}
  SetRegView 64
FunctionEnd
Function un.onInit
  SetRegView 64
FunctionEnd

!macro Quit
  ${If} ${FileExists} "$INSTDIR\PhoneDeck.exe"
    nsExec::Exec '"$INSTDIR\PhoneDeck.exe" --quit'
    Pop $0
    Sleep 1500
  ${EndIf}
!macroend

Section
  SetShellVarContext all
  !insertmacro Quit
  ; The app may need a moment to end. Without this, old and new files could end up mixed.
  StrCpy $1 0
  ${Do}
    ClearErrors
    Delete "$INSTDIR\PhoneDeck.exe"
    ${IfNot} ${Errors}
      ${ExitDo}
    ${EndIf}
    IntOp $1 $1 + 1
    ${If} $1 > 20
      MessageBox MB_ICONSTOP "PhoneDeck이 아직 켜져 있어요. 종료한 다음 다시 설치해 주세요." /SD IDOK
      SetErrorLevel 2
      Quit
    ${EndIf}
    Sleep 500
  ${Loop}
  RMDir /r "$INSTDIR\web"
  SetOutPath "$INSTDIR"
  File /r "${APP}/*"
  WriteUninstaller "$INSTDIR\uninstall.exe"
  CreateShortcut "$SMPROGRAMS\PhoneDeck.lnk" "$INSTDIR\PhoneDeck.exe"
  nsExec::Exec 'netsh advfirewall firewall delete rule name="PhoneDeck"'
  Pop $0
  nsExec::Exec 'netsh advfirewall firewall add rule name="PhoneDeck" dir=in action=allow protocol=TCP program="$INSTDIR\PhoneDeck.exe" remoteip=localsubnet profile=any'
  Pop $0
  ${If} $0 != 0
    MessageBox MB_ICONEXCLAMATION "방화벽에 등록하지 못했어요. 휴대폰이 연결되지 않으면 Windows 방화벽에서 PhoneDeck을 허용해 주세요." /SD IDOK
  ${EndIf}
  WriteRegStr HKLM "${KEY}" DisplayName "PhoneDeck"
  WriteRegStr HKLM "${KEY}" DisplayVersion "${VERSION}"
  WriteRegStr HKLM "${KEY}" DisplayIcon "$INSTDIR\PhoneDeck.exe"
  WriteRegStr HKLM "${KEY}" UninstallString '"$INSTDIR\uninstall.exe"'
  WriteRegStr HKLM "${KEY}" QuietUninstallString '"$INSTDIR\uninstall.exe" /S'
  WriteRegDWORD HKLM "${KEY}" NoModify 1
  WriteRegDWORD HKLM "${KEY}" NoRepair 1
  ; An update from inside the app starts it again.
  ${GetParameters} $R0
  ClearErrors
  ${GetOptions} $R0 "/RESTART" $R1
  ${IfNot} ${Errors}
    Call Launch
  ${EndIf}
SectionEnd

; Settings in %APPDATA%\PhoneDeck stay, so that installing again brings the buttons back.
Section Uninstall
  SetShellVarContext all
  !insertmacro Quit
  nsExec::Exec 'netsh advfirewall firewall delete rule name="PhoneDeck"'
  Pop $0
  Delete "$SMPROGRAMS\PhoneDeck.lnk"
  !include "${FILES}"
  RMDir "$INSTDIR"
  DeleteRegKey HKLM "${KEY}"
SectionEnd
