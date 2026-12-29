# C calls and unsafe code

The package has no `unsafe` block or `std.Unsafe`. Its own C bindings are `extern service Posix` in `net.blood`,
listed in `package.blood`. Linux only, little-endian LP64. The release uses static musl, the native tests glibc.
Blood slices pass a pointer and a 64-bit length, `@ptr` passes only the pointer. Buffers live through the call.
No binding uses epoll_event, stat, msghdr or sigaction.

Why C: descriptor-relative lookup without following links, nanosecond change time, polling thousands of descriptors
on one thread, sending a file without copying and reading blocked signals as events.

| C call | Used in (file: function) | Relies on |
|---|---|---|
| socket, setsockopt, bind, listen | process.blood: listener, set_one | AF_INET 2, AF_INET6 10, SOCK_STREAM 1, nonblock and cloexec use the open flag bits. SOL_SOCKET/SO_REUSEADDR 1/2, IPPROTO_IPV6/IPV6_V6ONLY 41/26, 4-byte int. The low 32 bits of the length register give socklen_t. |
| accept4 | main.blood: accept_all | In/out u32 length, 28 bytes available. sockaddr_in/in6 are 16/28 bytes, native family at 0, big-endian port at 2, address at 4/8. |
| recv, send | connection.blood: Conn.fill, Conn.push, send_continue | Nonblocking socket, ssize_t byte count within the slice. MSG_NOSIGNAL 16384, MSG_MORE 32768. |
| sendfile | connection.blood: Conn.push | In/out signed 64-bit off_t, size_t count. Zero at EOF after shrink. |
| shutdown | connection.blood: finish | SHUT_WR 1 leaves the read side open. |
| poll | main.blood: serve | nfds_t is unsigned long. PollFd is 8 bytes, i32/i16/i16 at 0/4/6. IN/OUT/ERR/HUP bits 1/4/8/16. |
| openat | files.blood: step, root_entry, process.blood: open_root | NUL-terminated paths, no creation mode needed. AT_FDCWD -100, O_RDONLY 0, O_NONBLOCK 2048, O_CLOEXEC 524288, O_PATH 2097152. Blood selects O_DIRECTORY and O_NOFOLLOW per CPU. |
| statx | files.blood: meta_of | 256 bytes, AT_SYMLINK_NOFOLLOW 256, AT_EMPTY_PATH 4096, STATX_BASIC_STATS 2047. Mode at 28, inode 32, size 40, ctime 96/104, mtime 112/120, device major/minor 136/140. |
| faccessat | files.blood: searchable, root_entry | X_OK 1 on dot, R_OK 4 on the open root with AT_EMPTY_PATH 4096. Both use AT_EACCESS 512. |
| close | files.blood: close_quietly | Each descriptor belongs to one Conn or call. No retry on error. |
| fcntl, write | log.blood: Log.open, Log.flush | F_GETFL 3, F_SETFL 4. O_NONBLOCK affects the shared stderr file description. Write may return a short count. Tests can substitute a nonblocking socket for stderr. |
| sigprocmask, signalfd | process.blood: signal_descriptor | Single thread, SIG_BLOCK 0, 128-byte sigset_t, bit n−1 for signal n (INT 2, TERM 15). SFD flags use the open flag bits. |
| read | main.blood: serve | One 128-byte signalfd_siginfo, u32 signal number at 0. |
| getrlimit, setrlimit | process.blood: raise_descriptor_limit | RLIMIT_NOFILE 7, two u64 (soft, hard). |
| __errno_location | net.blood: Posix methods with fails | Blood reads the thread's int errno on a negative result. Linux errno values in net.blood and connection.blood: transfer_error, EWOULDBLOCK = EAGAIN. |

`files.blood: children` uses Blood 0.0.25's `std.os.getdents64` through `std.os.FdAtSys`.
It calls `syscall` (217 on amd64, 61 on arm64), so no libc symbol named `getdents64` is needed.
Linux fills at most 65536 bytes with complete linux_dirent64 records, u16 length at 16, NUL-terminated name at 19.

`process.blood: peer_of` uses Blood's IP formatters. libc inet_ntop can spell the same IPv6 address
as `::192.0.2.1` or `::c000:201`. Only IPv4 and IPv4-mapped peers use dotted decimal here.

Tests in engine_tests.blood use std.os.unix_pair_nonblocking and transfer both descriptors to the test.
Posix.send in blocked_connection fills one end without blocking to exercise real EAGAIN.
Posix.recv in received, drain_peer and the resumed 100 test reads at most the supplied buffer.
Posix.send in the stop snapshot, deadline, interim and pipeline tests writes fixed request fragments to a nonblocking pair.
The CN-21 tests send a fragment with Posix.send, then Posix.shutdown(peer, 1) ends only the
write side. Posix.recv drains the blocked output into a bounded buffer before resuming the 100.
