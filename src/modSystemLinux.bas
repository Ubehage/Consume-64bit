Option Explicit

'Consume's calls into Linux, through the C library. src\modSystemWin.bas has the same procedures for Windows;
'modConsume calls only these. Paths go to the C library as bytes ending in a 0 (CText), never as a String.

Private Type TIMESPEC
  Seconds As LongLong
  Nanoseconds As LongLong
End Type

Private Declare Function LibcMmap Lib "libc.so.6" Alias "mmap" (ByVal Address As LongPtr, ByVal Length As LongPtr, ByVal Protect As Long, ByVal Flags As Long, ByVal Fd As Long, ByVal Offset As LongLong) As LongPtr
Private Declare Function LibcMunmap Lib "libc.so.6" Alias "munmap" (ByVal Address As LongPtr, ByVal Length As LongPtr) As Long
Private Declare Function LibcMlock Lib "libc.so.6" Alias "mlock" (ByVal Address As LongPtr, ByVal Length As LongPtr) As Long
Private Declare Function LibcErrno Lib "libc.so.6" Alias "__errno_location" () As LongPtr
Private Declare Function LibcUsleep Lib "libc.so.6" Alias "usleep" (ByVal Microseconds As Long) As Long
Private Declare Function LibcClockGetTime Lib "libc.so.6" Alias "clock_gettime" (ByVal Clock As Long, ByRef Time As TIMESPEC) As Long
Private Declare Function LibcOpen Lib "libc.so.6" Alias "open" (ByVal Path As LongPtr, ByVal Flags As Long, ByVal Mode As Long) As Long
Private Declare Function LibcRead Lib "libc.so.6" Alias "read" (ByVal Fd As Long, ByVal Buffer As LongPtr, ByVal Count As LongPtr) As LongPtr
Private Declare Function LibcWrite Lib "libc.so.6" Alias "write" (ByVal Fd As Long, ByVal Buffer As LongPtr, ByVal Count As LongPtr) As LongPtr
Private Declare Function LibcClose Lib "libc.so.6" Alias "close" (ByVal Fd As Long) As Long

Private Const PROT_READ_WRITE As Long = 3
Private Const MAP_PRIVATE_ANONYMOUS As Long = &H22
Private Const MAP_FAILED As LongPtr = -1
Private Const O_RDONLY As Long = 0
Private Const O_WRONLY As Long = 1
Private Const CLOCK_MONOTONIC As Long = 1
Private Const EPERM As Long = 1
Private Const ENOMEM As Long = 12
Private Const EAGAIN As Long = 11

'Linux promises memory it does not have and pays when the pages are touched: then its out-of-memory killer
'ends a process. So Consume asks for memory only while the system really has it (RAM and swap), and leaves this
'much, so the eating stops before the killer has to act.
Private Const RESERVE As LongLong = 67108864 '64 MB

'Gets ready: Consume tells Linux to end it first, before any other process, if memory runs out after all
'(oom_score_adj 1000; any process may raise its own).
Public Sub SystemStart(ByVal WillLock As Boolean)
  Dim Path() As Byte
  Dim Value() As Byte
  Dim Fd As Long
  CText "/proc/self/oom_score_adj", Path
  CText "1000", Value
  Fd = LibcOpen(VarPtr(Path(0)), O_WRONLY, 0)
  If (Fd >= 0) Then
    Call LibcWrite(Fd, VarPtr(Value(0)), 4)
    Call LibcClose(Fd)
  End If
End Sub

Public Function SystemHowToEnd() As String
  SystemHowToEnd = "Press Ctrl+C or close the terminal to end it; the memory is freed then."
End Function

'Returns the address of Size bytes of new memory, or 0 when the system has no more to give.
Public Function SystemAllocate(ByVal Size As LongLong) As LongPtr
  Dim Info As String
  Dim Address As LongPtr
  Info = ReadFileText("/proc/meminfo")
  If ((ValueOf(Info, "MemAvailable") + ValueOf(Info, "SwapFree")) < (Size + RESERVE)) Then Exit Function
  Address = LibcMmap(0, Size, PROT_READ_WRITE, MAP_PRIVATE_ANONYMOUS, -1, 0)
  If (Address <> MAP_FAILED) Then SystemAllocate = Address
End Function

Public Sub SystemFree(ByVal Address As LongPtr, ByVal Size As LongLong)
  Call LibcMunmap(Address, Size)
End Sub

'Locks memory in RAM. Returns "" when it is locked, else why not.
Public Function SystemLock(ByVal Address As LongPtr, ByVal Size As LongLong) As String
  Dim Code As Long
  If (ValueOf(ReadFileText("/proc/meminfo"), "MemAvailable") < (Size + RESERVE)) Then
    SystemLock = "Linux locks no more (no free RAM is left)"
    Exit Function
  End If
  If (LibcMlock(Address, Size) <> 0) Then
    Code = PeekLong(LibcErrno())
    Select Case Code
      Case ENOMEM
        SystemLock = "Linux locks no more (the limit is reached: ulimit -l)"
      Case EPERM
        SystemLock = "Linux locks no more (not allowed for this user)"
      Case EAGAIN
        SystemLock = "Linux locks no more (not possible now)"
      Case Else
        SystemLock = "Linux locks no more (error " & Code & ")"
    End Select
  End If
End Function

'How much of Consume is in RAM now: its resident set (VmRSS).
Public Function SystemInRam() As LongLong
  SystemInRam = ValueOf(ReadFileText("/proc/self/status"), "VmRSS")
End Function

Public Function SystemTicks() As LongLong
  Dim Clock As TIMESPEC
  Call LibcClockGetTime(CLOCK_MONOTONIC, Clock)
  SystemTicks = ((Clock.Seconds * 1000) + (Clock.Nanoseconds \ 1000000))
End Function

Public Sub SystemSleep(ByVal Milliseconds As Long)
  Call LibcUsleep(Milliseconds * 1000)
End Sub

'Returns the value of a line "Name:   1234 kB" of a /proc file, in bytes; 0 when there is none.
Private Function ValueOf(ByVal Text As String, ByVal Name As String) As LongLong
  Dim Index As Long
  Dim Character As String
  Dim Value As LongLong
  'With a line end put in front, the line's start is found the same way for the first line; Index is then where
  'the name starts in Text.
  Index = InStr(vbLf & Text, vbLf & Name & ":")
  If (Index = 0) Then Exit Function
  Index = (Index + Len(Name) + 1)
  Do While (Index <= Len(Text))
    Character = Mid$(Text, Index, 1)
    If ((Character >= "0") And (Character <= "9")) Then
      Value = ((Value * 10) + (Asc(Character) - 48))
    ElseIf (Character <> " ") And (Character <> vbTab) Then
      Exit Do
    End If
    Index = (Index + 1)
  Loop
  ValueOf = (Value * 1024)
End Function

'Reads a whole (small) file of the system, such as /proc/meminfo, as text.
Private Function ReadFileText(ByVal PathText As String) As String
  Dim Path() As Byte
  Dim Buffer() As Byte
  Dim Fd As Long
  Dim Count As LongPtr
  Dim Index As Long
  Dim Text As String
  CText PathText, Path
  ReDim Buffer(0 To 16383)
  Fd = LibcOpen(VarPtr(Path(0)), O_RDONLY, 0)
  If (Fd < 0) Then Exit Function
  Do
    Count = LibcRead(Fd, VarPtr(Buffer(0)), 16384)
    If (Count <= 0) Then Exit Do
    For Index = 0 To (Count - 1)
      Text = Text & Chr$(Buffer(Index))
    Next Index
  Loop
  Call LibcClose(Fd)
  ReadFileText = Text
End Function

'Makes the bytes of a plain ASCII text with a 0 after them, for the C library.
Private Sub CText(ByVal Text As String, Bytes() As Byte)
  Dim Index As Long
  ReDim Bytes(0 To Len(Text))
  For Index = 1 To Len(Text)
    Bytes(Index - 1) = Asc(Mid$(Text, Index, 1))
  Next Index
End Sub
