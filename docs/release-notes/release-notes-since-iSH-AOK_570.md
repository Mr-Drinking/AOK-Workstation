# Release Notes Since `builds/iSH-AOK_569`

10 commits. 570 is 1.3.1 again: it replaces 569 as the App Store
version's build, with two fixes to LLM Chat. Everything in
[569's notes](release-notes-since-iSH-AOK_569.md) applies to 570 too.

## Before you update

**Saved sessions from 569 will not restore.** An image is tied to the build that
saved it. The guest boots fresh, and the resume picker marks such an image "can't be
restored".

## Fixed

- **A long reply in LLM Chat no longer uses up memory.** While a long piece of code
  arrived, the chat drew it again and again as one very large picture. On a Mac that
  reached the 16 GB an iPad app is allowed, and the system ended AOK. The chat now
  draws only what is on screen.
- **A reply is saved while it arrives.** It used to be saved only once complete, so
  one cut short was lost. It is now saved every two seconds and whenever the app
  leaves the front; a reply that was cut short is marked "(interrupted)".
- **Choose Model lists every model.** It stopped at 80, and OpenRouter has more than
  460. The list can now be searched, and a server that marks models as free, as
  OpenRouter does, gets an All / Free switch. `/models` takes words to search for, and
  `/models free` lists the free ones.
- **Code blocks in a chat are as wide as their code**, up to the bubble's limit. They
  were only as wide as the text around them.

[llm-chat.md](../../opt/AOK/docs/llm-chat.md) describes all of it.

## Tested

The guest regression suite on all five roots, on an M5 MacBook Air and on an M4 iPad
Pro, booting each root on the iPad. Both machines ran the same tests as for 569:

| Root | Tests | Failures on the Mac | Failures on the iPad |
|---|---|---|---|
| i386 Alpine | 468 | 0 | 0 |
| amd64 Alpine | 488 | 0 | 1 |
| arm64 Alpine | 405 | 0 | 0 |
| riscv64 Alpine | 397 | 0 | 0 |
| arm64 Devuan (glibc) | 405 | 0 | 0 |

The one failure, `connect_refused_adjacent`, was the test's and not AOK's. It picks
ports at random, and on an iPad a few of them do not simply refuse a connection: 62078,
one that some iOS service holds, and the one after 65535. The test now allows for them
and passed 1,000 runs out of 1,000 on the iPad. The end-to-end test passed 7 of 7 on the
Mac.

The chat fix was tested with a fake server that streams 30 KB of code over two
minutes. In the iPad simulator, 569's chat code passed 4.7 GB in 80 seconds and was
stopped there; 570's peaked at 65 MB and finished. On an M4 iPad Pro, 570's reply
arrived whole and free memory dipped by 13 MB. Ended partway through a reply, 569's
chat code kept none of it; 570 kept it, in the simulator and on the iPad.
