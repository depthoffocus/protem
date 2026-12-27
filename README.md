# Protem - a macOS menu bar script runner


![Screenshot of all main windows of the app](docs/protem-screenshot.png)


**Protem** (*pro tempore*, “*for the time being*") is a Mac menu bar utility for running ad-hoc servers and other long-running tasks as shell scripts (in `/bin/sh`). From version 1.0.3 this is an Apple Silicon app targeting macOS 26 and above.
    
You may find it useful if you are tinkering with different LLM servers, running web servers etc.; really any daemon or long-running task you need to play with for a bit before you create a LaunchAgent task to keep it around for the long term.  
  
You can:  
  
- “tail” the log in the **Log Monitor** with simplified highlighting and filtering (show only matching rows, exclude matching rows), which also has a button to reveal the log folder in Finder
- choose to reset or rotate a few copies of the log on task startup,  
- configure environment variables in the task's environment (and also use them in your script, `$FOO`, `$BAR` etc.),
- set Protem to open at login *(though at the moment its task does not start until you start it)*,
- and assign convenient icons to the profiles so you know which is currently enabled (to edit, click the profile’s icon in the **Task Profiles** list).
  
For example, set up a command like this, and you have a webserver serving the html/ folder in your home folder:   
  
```sh
cd /Users/yourname/html
/usr/bin/python3 -m http.server 8000 2>&1
```
  
Protem runs only one task at a time, but a task script can start various commands simultaneously with a pattern like this:  
  
```sh
/some/path/bin/task_one   2>&1 | sed 's/^/TASK1: /' &
/some/path/bin/task_two   2>&1 | sed 's/^/TASK2: /' &
/some/path/bin/task_three 2>&1 | sed 's/^/TASK3: /' &
```
  
*(You do not need to add* `wait` *at the end; Protem handles that for you in a shell wrapper that also handles cleanly shutting down background tasks)*  
  
In the log viewer you can then filter/highlight the output by searching for lines starting with e.g. `TASK1:`  
  
Environment variables are set before the shell runs, but your own `.zshrc` etc. will not run. So if you have any variables you want to include you might wish to source them, e.g.:  
  
```sh
source ~/.local/bin/env
```

The app should run on macOS 26 (Tahoe) and later, though has only really been tested on macOS 27.
  
## Important: Protem is an unsigned (unnotarized) app  
  
I do not have an Apple Developer Program subscription, so Protem is currently an unsigned app. **Use at your own risk**. The source code is here for you to inspect. 
  
macOS will correctly warn you that you should not really trust unsigned apps, and refuse to run it.  
  
You can tell it that you wish to trust the app via the usual [macOS Settings tool](https://support.apple.com/en-gb/guide/mac-help/mh40617/mac) process or by opening Terminal and casting this little magic spell:  
  
```sh
xattr -d com.apple.quarantine /Applications/Protem.app
```
  
  
## Background

Protem is just an app I made for myself that I thought others might be interested in. For me it is part "personal software", part “eat your own dogfood” experiment.  
  
When using local open-weights LLMs, I often find myself switching between different inference server commands to test different models. Many inference engines have their own macOS menu bar apps, but not all, and it is often the case that I want to configure something (a port, a command line switch etc.) they do not easily expose.  
  
I wanted a tool that would allow me to tinker more quickly, where I would not accidentally snuff out my clanker friend mid-coding-session by closing the wrong Terminal window. I explored using Sveinbjorn Thordarson’s excellent and venerable [Platypus](https://sveinbjorn.org/platypus), which has helped me out many times in the past, but as I got started, I realised that I would like some other features.  
  
That presented an opportunity to do some desktop app development with local AI. I am familiar with macOS and experienced as a coder, but have never done any Swift development, so at the time of writing this app was written essentially entirely by [Qwen 3.8 27B](https://huggingface.co/Qwen/Qwen3.8-27B) and [Muse Glimmer 1.5](https://dev.meta.ai/docs/muse-glimmer) on an M1 Max running in [Splash](https://inco.ai/products/#splash) thanks to Erik Paperniuk’s outstanding [M1/M2 fork](https://paperniuk.com), using the Zed editor and its coding agent.   
  
This was a human-in-the-loop process rather than a one-shot prompt. Qwen acquits itself surprisingly well for this kind of work. The code is a bit rough around the edges, and there are no unit tests or GUI tests at this point, but I am not really looking to run this as an open source project or accept PRs in general.
  
I may make improvements or add things as I need them. But you should feel free to take the code and adapt it, or ask your AI to do that for you. If you think there is a change I really should look at, fork it and @ me.

## Building

Build with: `make build`; run with `make run`. You can build the `.app` bundle with `make app` (release version, universal) or `make app-dev` (dev version, Apple Silicon); check out the comments in the `Makefile` and `scripts/package-app.sh` for details. Building may require the macOS 27.2 version of the developer tools.
