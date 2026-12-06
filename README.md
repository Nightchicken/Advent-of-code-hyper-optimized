I usually program in C, this is mainly a project to see how well I can optimize code in Zig. This project uses Zig 0.17.1, with inputs in the inputs folder.
The code is meant to be single threaded,

Here is my set up:

OS: Ubuntu 24.04.5 LTS x86_64 
Host: Framework 16 (AMD Ryzen 7040 Series) A9 
Kernel: 7.0.0-44-generic 
Terminal: Kitty
CPU: AMD Ryzen 9 7940HS w/ Radeon 780M Graphics (16) @ 5.263GHz 
GPU: AMD ATI Radeon RX 7700S/7600/7600S/7600M XT/PRO W7600 
GPU: AMD ATI c5:00.0 Phoenix1 
Memory: 4227MiB / 15165MiB 

The run time I managed to get


| Day     | Part                  | Puzzle                         | Cold (µs) | Warm (µs) |
|---------|-----------------------|--------------------------------|----------:|----------:|
| 1       | 1 & 2 (one pass)      | Number counts                  |        16 |        15 |
| 2       | 1                     | Colour wheel distance          |       2.1 |       1.9 |
| 2       | 2                     | Sorted wheel distance          |       1.6 |       1.5 |
| 2       | Day total             |                                |        36 |        29 |
| 3       | 1                     | Axis-aligned squares           |        13 |        13 |
| 3       | 2                     | All squares                    |       107 |        96 |
| 3       | Day total             |                                |       124 |       120 |
| 4       | 1 & 2 (one pass)      | Barcode unit cost / whole file |        72 |        67 |
| 5       | Parse                 |                                |       0.2 |       0.2 |
| 5       | 1                     | Values in 3 presses            |       3.2 |       3.1 |
| 5       | 2                     | Values on a 4-digit screen     |       128 |       123 |
| 5       | Day total             |                                |       135 |       131 |
| 6       | Parse                 |                                |        54 |        45 |
| 6       | 1                     | Middle light                   |        41 |        34 |
| 6       | 2                     | Place grid, find light 2026    |        18 |        17 |
| 6       | Day total             |                                |       119 |       103 |
| **All** | **Sum of day totals** |                                |  **~500** |  **~465** |

Measured over 300 runs each in a ReleaseFast build. 

