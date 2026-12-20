Option Explicit

'Consume eats memory until it is ended: its console window closed, Ctrl+C, or killed. The system frees all the
'memory of a process when it ends, however it ends, so Consume has no clean-up of its own and needs none. That
'is the safety switch (CLAUDE.md): one process, nothing that could outlive it.
'
'The calls into the system are in modSystem: src\modSystemWin.bas for Windows, src\modSystemLinux.bas for Linux,
'with the same procedures. This module is the same on both.

Public Const APP_VERSION As String = "1.0.0"

Private Const MEGABYTE As LongLong = 1048576
Private Const GIGABYTE As Double = 1073741824#
Private Const PAGE_SIZE As LongLong = 4096
Private Const BIG_CHUNK As LongLong = 67108864 'Memory is eaten in chunks of 64 MB, ...
Private Const SMALL_CHUNK As LongLong = 1048576 '... halved near the limit down to 1 MB.
Private Const TOUCH_INTERVAL As Long = 3000 'Milliseconds between two passes over the eaten pages.
Private Const STATUS_INTERVAL As Long = 250 'Milliseconds between two updates of the status line.
Private Const LARGEST_AMOUNT As Double = 1.12589990684262E+15 '1024 TB

Private Const EXIT_HELP As Long = 0
Private Const EXIT_WRONG_ARGUMENTS As Long = 1

Private Chunks() As LongPtr 'The address of each eaten chunk, ...
Private ChunkSizes() As LongLong '... and its size.
Private ChunkCount As Long
Private Eaten As LongLong
Private Target As LongLong 'How much to eat; 0 is all there is.
Private WantLock As Boolean
Private Locked As LongLong
Private LockStopped As Boolean 'Locking failed: nothing more is eaten.
Private TouchValue As Long
Private Eating As Boolean
Private StatusLength As Long
Private StatusTicks As LongLong

Function Main() As Long
  Dim Result As Long
  Console.Show
  Result = ReadArguments(Command())
  If (Result >= 0) Then
    Main = Result
    Exit Function
  End If
  ReDim Chunks(0 To 63)
  ReDim ChunkSizes(0 To 63)
  Call SystemStart(WantLock)
  If (Target = 0) Then
    Console.WriteText "Consume " & APP_VERSION & ": eating all the memory it can get"
  Else
    Console.WriteText "Consume " & APP_VERSION & ": eating " & SizeText(Target)
  End If
  If WantLock Then Console.WriteText ", locked in RAM"
  Console.WriteLine "."
  Console.WriteLine SystemHowToEnd()
  Console.WriteLine
  Eating = True
  EatMore
  Eating = False
  ShowStatus True
  Hold
End Function

'Reads the command line. Returns the exit code when the program is to end now (help, wrong arguments), else -1
'with Target and WantLock set.
Private Function ReadArguments(ByVal Line As String) As Long
  Dim Words() As String
  Dim Count As Long
  Dim Index As Long
  Dim Word As String
  Dim Name As String
  Dim HaveAmount As Boolean

  Count = SplitWords(Line, Words)
  For Index = 0 To (Count - 1)
    Word = Words(Index)
    Name = OptionName(Word)
    If (Len(Name) > 0) Then
      Select Case Name
        Case "l", "lock"
          WantLock = True
        Case "h", "help", "?"
          ShowHelp
          ReadArguments = EXIT_HELP
          Exit Function
        Case Else
          ReadArguments = WrongArguments("unknown option " & Word)
          Exit Function
      End Select
    Else
      If HaveAmount Then
        ReadArguments = WrongArguments("only one amount can be given, not " & Word)
        Exit Function
      End If
      If Not ReadAmount(Word, Target) Then
        ReadArguments = WrongArguments(Word & " is not an amount such as 512M, 8G or 1.5T")
        Exit Function
      End If
      HaveAmount = True
    End If
  Next Index
  ReadArguments = -1
End Function

'Returns an option's name in lower case without its -, -- or /, or "" when the word is no option.
Private Function OptionName(ByVal Word As String) As String
  If (Left$(Word, 2) = "--") Then
    OptionName = LCase$(Mid$(Word, 3))
  ElseIf ((Left$(Word, 1) = "-") Or (Left$(Word, 1) = "/")) Then
    OptionName = LCase$(Mid$(Word, 2))
  End If
  If (Len(Word) < 2) Then OptionName = ""
End Function

'Splits the command line at spaces and tabs; quotes around a word are left out. Returns the number of words.
Private Function SplitWords(ByVal Line As String, Words() As String) As Long
  Dim Index As Long
  Dim Character As String
  Dim Word As String
  Dim InWord As Boolean
  Dim Count As Long

  ReDim Words(0 To 7)
  For Index = 1 To (Len(Line) + 1)
    If (Index <= Len(Line)) Then Character = Mid$(Line, Index, 1) Else Character = " "
    If ((Character = " ") Or (Character = vbTab)) Then
      If InWord Then
        If (Count > UBound(Words)) Then ReDim Preserve Words(0 To ((Count * 2) - 1))
        Words(Count) = Word
        Count = (Count + 1)
        Word = ""
        InWord = False
      End If
    ElseIf (Character = """") Then
      InWord = True
    Else
      Word = Word & Character
      InWord = True
    End If
  Next Index
  SplitWords = Count
End Function

'Reads an amount: a number (a decimal point or comma allowed) and a unit, K, M, G or T, with or without a B
'after it, in any case; a number alone is megabytes. The result is rounded up to whole pages.
Private Function ReadAmount(ByVal Word As String, ByRef Bytes As LongLong) As Boolean
  Dim Index As Long
  Dim Character As String
  Dim Value As Double
  Dim Scale As Double
  Dim Digits As Long
  Dim Unit As String
  Dim Point As Boolean
  Dim Size As Double

  Scale = 1
  For Index = 1 To Len(Word)
    Character = Mid$(Word, Index, 1)
    If ((Character >= "0") And (Character <= "9")) Then
      If Point Then
        Scale = (Scale / 10)
        Value = (Value + ((Asc(Character) - 48) * Scale))
      Else
        Value = ((Value * 10) + (Asc(Character) - 48))
      End If
      Digits = (Digits + 1)
      If (Digits > 15) Then Exit Function
    ElseIf (((Character = ".") Or (Character = ",")) And Not Point) Then
      Point = True
    Else
      Exit For
    End If
  Next Index
  If (Digits = 0) Then Exit Function
  Unit = UCase$(Mid$(Word, Index))
  If (Right$(Unit, 1) = "B") Then Unit = Left$(Unit, (Len(Unit) - 1))
  Select Case Unit
    Case "K"
      Size = (Value * 1024)
    Case "", "M"
      Size = (Value * MEGABYTE)
    Case "G"
      Size = (Value * GIGABYTE)
    Case "T"
      Size = ((Value * GIGABYTE) * 1024)
    Case Else
      Exit Function
  End Select
  If ((Size < 1) Or (Size > LARGEST_AMOUNT)) Then Exit Function
  Bytes = (Int((Size + (PAGE_SIZE - 1)) / PAGE_SIZE) * PAGE_SIZE)
  ReadAmount = True
End Function

Private Function WrongArguments(ByVal Problem As String) As Long
  Console.WriteLine "Consume: " & Problem & "."
  Console.WriteLine "Type consume -help to see how it is used."
  WrongArguments = EXIT_WRONG_ARGUMENTS
End Function

Private Sub ShowHelp()
  Console.WriteLine "Consume " & APP_VERSION & ": eats memory and holds it until it is ended."
  Console.WriteLine
  Console.WriteLine "Usage: consume [amount] [-lock]"
  Console.WriteLine
  Console.WriteLine "  amount      How much to eat, such as 512M, 8G or 1.5T (K, M, G, T count in"
  Console.WriteLine "              1024s). A number alone is megabytes. Without an amount, Consume"
  Console.WriteLine "              eats all the memory it can get, and takes more when some is freed."
  Console.WriteLine "  -l, -lock   Lock the eaten memory in RAM, so it cannot be paged out. Consume"
  Console.WriteLine "              then eats only as much as the system lets it lock."
  Console.WriteLine "  -h, -help   Show this text."
  Console.WriteLine
  Console.WriteLine "Options may also start with -- or /."
  Console.WriteLine SystemHowToEnd()
  Console.WriteLine
  Console.WriteLine "Warning: without an amount, Consume takes all the memory there is. The computer"
  Console.WriteLine "may become very slow or stop responding until Consume ends."
End Sub

'Eats until the target is reached, or until the system gives no more: then the next call tries again.
Private Sub EatMore()
  Dim Size As LongLong
  Dim Address As LongPtr
  Dim Problem As String

  If LockStopped Then Exit Sub
  Size = BIG_CHUNK
  Do
    If (Target > 0) Then
      If (Eaten >= Target) Then Exit Do
      If ((Target - Eaten) < Size) Then Size = (Target - Eaten)
    End If
    Address = SystemAllocate(Size)
    If (Address = 0) Then
      If (Size <= SMALL_CHUNK) Then Exit Do
      Size = (((Size \ 2) \ PAGE_SIZE) * PAGE_SIZE)
    Else
      If WantLock Then
        Problem = SystemLock(Address, Size)
        If (Len(Problem) > 0) Then
          Call SystemFree(Address, Size)
          If (Size <= SMALL_CHUNK) Then
            LockStopped = True
            ShowNote "Locked " & SizeText(Locked) & "; " & Problem & "."
            Exit Do
          End If
          Size = (((Size \ 2) \ PAGE_SIZE) * PAGE_SIZE)
          Address = 0
        Else
          Locked = (Locked + Size)
        End If
      End If
      If (Address <> 0) Then
        TouchChunk Address, Size
        AddChunk Address, Size
        ShowStatus False
      End If
    End If
  Loop
End Sub

Private Sub AddChunk(ByVal Address As LongPtr, ByVal Size As LongLong)
  If (ChunkCount > UBound(Chunks)) Then
    ReDim Preserve Chunks(0 To ((ChunkCount * 2) - 1))
    ReDim Preserve ChunkSizes(0 To ((ChunkCount * 2) - 1))
  End If
  Chunks(ChunkCount) = Address
  ChunkSizes(ChunkCount) = Size
  ChunkCount = (ChunkCount + 1)
  Eaten = (Eaten + Size)
End Sub

'Writes one byte of every page, so the system has to keep the page in RAM (or bring it back).
Private Sub TouchChunk(ByVal Address As LongPtr, ByVal Size As LongLong)
  Dim Page As LongPtr
  Dim Last As LongPtr
  Last = (Address + (Size - 1))
  For Page = Address To Last Step PAGE_SIZE
    PokeByte Page, TouchValue
  Next Page
End Sub

'Holds the memory until the program is ended. Every few seconds the pages are touched again (unless they are
'locked, which keeps them in RAM anyway), so the system must keep them in use, and more is eaten when the target
'is not reached yet.
Private Sub Hold()
  Dim Index As Long
  Dim NextTouch As LongLong
  Do
    NextTouch = (SystemTicks() + TOUCH_INTERVAL)
    Do While (SystemTicks() < NextTouch)
      SystemSleep STATUS_INTERVAL
      ShowStatus False
    Loop
    If Not WantLock Then
      TouchValue = ((TouchValue + 1) Mod 256)
      For Index = 0 To (ChunkCount - 1)
        TouchChunk Chunks(Index), ChunkSizes(Index)
        ShowStatus False
      Next Index
    End If
    If (Target = 0) Or (Eaten < Target) Then
      Eating = True
      EatMore
      Eating = False
    End If
  Loop
End Sub

'Rewrites the status line in place, at most every STATUS_INTERVAL unless Force is True.
Private Sub ShowStatus(ByVal Force As Boolean)
  Dim Ticks As LongLong
  Dim Text As String
  Ticks = SystemTicks()
  If (Not Force) And ((Ticks - StatusTicks) < STATUS_INTERVAL) Then Exit Sub
  StatusTicks = Ticks
  If Eating Then Text = "Eating " Else Text = "Holding "
  Text = Text & SizeText(Eaten)
  If (Target > 0) Then Text = Text & " of " & SizeText(Target)
  Text = Text & ", " & SizeText(SystemInRam()) & " in RAM"
  If WantLock Then Text = Text & ", " & SizeText(Locked) & " locked"
  Console.WriteText vbCr & Text & Space$(MaxOf(0, (StatusLength - Len(Text))))
  StatusLength = Len(Text)
End Sub

'Writes a line of its own above the status line.
Private Sub ShowNote(ByVal Text As String)
  Console.WriteText vbCr & Space$(StatusLength) & vbCr
  Console.WriteLine Text
  StatusLength = 0
  ShowStatus True
End Sub

Private Function SizeText(ByVal Bytes As LongLong) As String
  If (Bytes < (MEGABYTE * 1000)) Then
    SizeText = CStr(Bytes \ MEGABYTE) & " MB"
  Else
    SizeText = Format$(Bytes / GIGABYTE, "0.0") & " GB"
  End If
End Function

Private Function MaxOf(ByVal A As Long, ByVal B As Long) As Long
  If (A > B) Then MaxOf = A Else MaxOf = B
End Function
