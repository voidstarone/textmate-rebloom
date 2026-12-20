#ifndef DAP_PROCESS_H_9TB3XK6R
#define DAP_PROCESS_H_9TB3XK6R

#include <sys/time.h>
#include <sys/types.h>

namespace dap
{
	// A process ID with the time the process started, so a process that got the ID
	// later is not mistaken for it.
	struct process_t
	{
		static process_t with_pid (pid_t pid); // false when there is none, or it is not the user’s

		explicit operator bool () const { return _pid > 1; }
		pid_t pid () const              { return _pid; }

		bool started_after (timeval const& time) const;
		bool is_running () const; // false also for zombies
		void kill () const;       // does nothing unless is_running()

	private:
		pid_t _pid     = 0;
		timeval _start = { };
	};

} /* dap */

#endif /* end of include guard: DAP_PROCESS_H_9TB3XK6R */
