Option Explicit

'Consume's calls into Windows. src\modSystemLinux.bas has the same procedures for Linux; modConsume calls only
'these.

Private Type PROCESS_MEMORY_COUNTERS
  Size As Long
  PageFaultCount As Long
  PeakWorkingSetSize As LongPtr
  WorkingSetSize As LongPtr
  QuotaPeakPagedPoolUsage As LongPtr
  QuotaPagedPoolUsage As LongPtr
  QuotaPeakNonPagedPoolUsage As LongPtr
  QuotaNonPagedPoolUsage As LongPtr
  PagefileUsage As LongPtr
  PeakPagefileUsage As LongPtr
End Type

Private Type LUID
  LowPart As Long
  HighPart As Long
End Type

Private Type TOKEN_PRIVILEGES
  PrivilegeCount As Long
  LowPart As Long
  HighPart As Long
  Attributes As Long
End Type

Private Declare Function VirtualAlloc Lib "kernel32" (ByVal Address As LongPtr, ByVal Size As LongPtr, ByVal AllocationType As Long, ByVal Protect As Long) As LongPtr
Private Declare Function VirtualFree Lib "kernel32" (ByVal Address As LongPtr, ByVal Size As LongPtr, ByVal FreeType As Long) As Long
Private Declare Function VirtualLock Lib "kernel32" (ByVal Address As LongPtr, ByVal Size As LongPtr) As Long
Private Declare Function GetCurrentProcess Lib "kernel32" () As LongPtr
Private Declare Function GetProcessWorkingSetSize Lib "kernel32" (ByVal Process As LongPtr, ByRef Minimum As LongPtr, ByRef Maximum As LongPtr) As Long
Private Declare Function SetProcessWorkingSetSize Lib "kernel32" (ByVal Process As LongPtr, ByVal Minimum As LongPtr, ByVal Maximum As LongPtr) As Long
Private Declare Function K32GetProcessMemoryInfo Lib "kernel32" (ByVal Process As LongPtr, ByRef Counters As PROCESS_MEMORY_COUNTERS, ByVal Size As Long) As Long
Private Declare Function GetLastError Lib "kernel32" () As Long
Private Declare Function GetTickCount64 Lib "kernel32" () As LongLong
Private Declare Sub Sleep Lib "kernel32" (ByVal Milliseconds As Long)
Private Declare Function CloseHandle Lib "kernel32" (ByVal Handle As LongPtr) As Long
Private Declare Function OpenProcessToken Lib "advapi32" (ByVal Process As LongPtr, ByVal Access As Long, ByRef Token As LongPtr) As Long
Private Declare Function LookupPrivilegeValueW Lib "advapi32" (ByVal SystemName As LongPtr, ByVal Name As LongPtr, ByRef Id As LUID) As Long
Private Declare Function AdjustTokenPrivileges Lib "advapi32" (ByVal Token As LongPtr, ByVal DisableAll As Long, ByRef NewState As TOKEN_PRIVILEGES, ByVal Length As Long, ByVal PreviousState As LongPtr, ByVal ReturnLength As LongPtr) As Long

Private Const MEM_COMMIT As Long = &H1000
Private Const MEM_RESERVE As Long = &H2000
Private Const MEM_RELEASE As Long = &H8000&
Private Const PAGE_READWRITE As Long = 4
Private Const TOKEN_ADJUST_PRIVILEGES As Long = &H20
Private Const TOKEN_QUERY As Long = 8
Private Const SE_PRIVILEGE_ENABLED As Long = 2

'Room in the working set for Consume's own code and data beside the locked memory (MemEater uses the same).
Private Const LOCK_EXTRA_MINIMUM As LongLong = 33554432 '32 MB
Private Const LOCK_EXTRA_MAXIMUM As LongLong = 100663296 '96 MB

Private LockedBytes As LongLong

'Gets ready: to lock memory, the process needs the right to raise its working set (every account has it, but it
'is switched off).
Public Sub SystemStart(ByVal WillLock As Boolean)
  Dim Token As LongPtr
  Dim Id As LUID
  Dim Privileges As TOKEN_PRIVILEGES
  Dim Name As String
  If Not WillLock Then Exit Sub
  If (OpenProcessToken(GetCurrentProcess(), (TOKEN_ADJUST_PRIVILEGES Or TOKEN_QUERY), Token) = 0) Then Exit Sub
  Name = "SeIncreaseWorkingSetPrivilege"
  If (LookupPrivilegeValueW(0, StrPtr(Name), Id) <> 0) Then
    Privileges.PrivilegeCount = 1
    Privileges.LowPart = Id.LowPart
    Privileges.HighPart = Id.HighPart
    Privileges.Attributes = SE_PRIVILEGE_ENABLED
    Call AdjustTokenPrivileges(Token, 0, Privileges, Len(Privileges), 0, 0)
  End If
  Call CloseHandle(Token)
End Sub

Public Function SystemHowToEnd() As String
  SystemHowToEnd = "Close this window or press Ctrl+C to end it; the memory is freed then."
End Function

'Returns the address of Size bytes of new memory, or 0 when Windows gives no more (the commit limit is reached).
Public Function SystemAllocate(ByVal Size As LongLong) As LongPtr
  SystemAllocate = VirtualAlloc(0, Size, (MEM_COMMIT Or MEM_RESERVE), PAGE_READWRITE)
End Function

Public Sub SystemFree(ByVal Address As LongPtr, ByVal Size As LongLong)
  Call VirtualFree(Address, 0, MEM_RELEASE)
End Sub

'Locks memory in RAM. Returns "" when it is locked, else why not. The working set must grow first: Windows locks
'no more than the working set's minimum holds.
Public Function SystemLock(ByVal Address As LongPtr, ByVal Size As LongLong) As String
  Dim Code As Long
  If (SetProcessWorkingSetSize(GetCurrentProcess(), (LockedBytes + Size + LOCK_EXTRA_MINIMUM), (LockedBytes + Size + LOCK_EXTRA_MAXIMUM)) = 0) Then
    Code = GetLastError()
    SystemLock = "Windows locks no more (" & ErrorText(Code) & ")"
    Exit Function
  End If
  If (VirtualLock(Address, Size) = 0) Then
    Code = GetLastError()
    SystemLock = "Windows locks no more (" & ErrorText(Code) & ")"
    Call SetProcessWorkingSetSize(GetCurrentProcess(), (LockedBytes + LOCK_EXTRA_MINIMUM), (LockedBytes + LOCK_EXTRA_MAXIMUM))
    Exit Function
  End If
  LockedBytes = (LockedBytes + Size)
End Function

Private Function ErrorText(ByVal Code As Long) As String
  Select Case Code
    Case 1450
      ErrorText = "not enough system resources"
    Case 1453
      ErrorText = "the working set quota is too small"
    Case 1455
      ErrorText = "the page file is too small"
    Case 8
      ErrorText = "not enough memory"
    Case 1314
      ErrorText = "a privilege is missing"
    Case Else
      ErrorText = "error " & Code
  End Select
End Function

'How much of Consume is in RAM now: its working set.
Public Function SystemInRam() As LongLong
  Dim Counters As PROCESS_MEMORY_COUNTERS
  Counters.Size = Len(Counters)
  If (K32GetProcessMemoryInfo(GetCurrentProcess(), Counters, Len(Counters)) <> 0) Then SystemInRam = Counters.WorkingSetSize
End Function

Public Function SystemTicks() As LongLong
  SystemTicks = GetTickCount64()
End Function

Public Sub SystemSleep(ByVal Milliseconds As Long)
  Sleep Milliseconds
End Sub
