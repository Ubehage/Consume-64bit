# Consume (1.0.0)

Consume is a small console program that eats memory and holds it until you end it. It takes all the memory there is, RAM and pagefile or swap, and takes more whenever some is freed.  
When you close its window, press Ctrl+C or kill it, the system frees everything at once.
  
It runs on Windows and Linux (64-bit).  
It is written in the language of Visual Basic 6 and compiled to native code with [UBE](https://github.com/Ubehage/UBE-Basic).
  
> **Warning:** without an amount specified, Consume takes every bit of memory there is.  
> The computer may become very slow or stop responding, and other programs may fail for lack of memory, until Consume ends.  
> Save your work first.

## Screenshots

### Windows: all the memory, locked in RAM
![Consume on Windows](screenshot-windows.png)

### Linux: all the memory, RAM and swap
![Consume on Linux](screenshot-linux.png)

## Usage

```
consume [amount] [-lock]
```

| Argument | What it does |
|---|---|
| `amount` | How much to eat: `512M`, `8G`, `1.5T` (K, M, G and T count in 1024s; `GB` works too). A number alone is megabytes. Without an amount, Consume eats all it can get. |
| `-l`, `-lock` | Locks the eaten memory in RAM, so the system cannot page it out. Consume then eats only as much as the system lets it lock. |
| `-h`, `-help` | Shows the help. |

Options may also start with `--` or `/`. Wrong arguments give a message and exit code 1.

Examples: `consume` (everything), `consume 4G` (4 GB), `consume 2G -lock` (2 GB that stays in RAM).

While it runs, one line shows what it holds:

```
Consume 1.0.0: eating 1.0 GB.
Close this window or press Ctrl+C to end it; the memory is freed then.

Holding 1.0 GB of 1.0 GB, 1.0 GB in RAM
```

## How it works

- **One process.** All the memory belongs to Consume's own process, so it is always freed when that process
  ends, however it ends: the window closed, Ctrl+C, killed or crashed. Nothing is left behind.
- **The memory is really used.** Every page is written when it is eaten, and again every 3 seconds, so the
  system has to keep it in RAM and move other programs to the page file or swap.
- **Windows:** Consume eats until the commit limit is reached. If Windows manages the page file, it grows the
  page file when memory runs short, and Consume takes that too; Windows keeps the larger page file until it
  is restarted. Locked memory needs a larger working set, which Windows gives up to a point.
- **Linux:** Linux promises memory it does not have and kills a process when the promise fails. Consume asks
  only for memory the system really has (RAM and swap), leaving 64 MB, and marks itself as the first process
  to kill if memory runs out after all. Locking is limited by `ulimit -l` for an ordinary user; root has no
  limit.

## Building

You need UBE and LLVM (see UBE's Readme). Then:

```
ube Consume.ube Consume.exe
ube ConsumeLinux.ube consume -target linux
```

## Recent Changes (20. Dec 2026, version 1.0.0)

- The first version: eats all memory or a given amount, optionally locked in RAM, on Windows and Linux.
