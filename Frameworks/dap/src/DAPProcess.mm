#include "DAPProcess.h"
#include <oak/misc.h>
#include <signal.h>
#include <sys/proc.h>
#include <sys/sysctl.h>
#include <unistd.h>

static bool get_process_info (pid_t pid, kinfo_proc& info)
{
	int mib[] = { CTL_KERN, KERN_PROC, KERN_PROC_PID, pid };
	size_t size = sizeof(info);
	return sysctl(mib, sizeofA(mib), &info, &size, nullptr, 0) == 0 && size == sizeof(info) && info.kp_proc.p_pid == pid;
}

namespace dap
{
	process_t process_t::with_pid (pid_t pid)
	{
		process_t res;
		kinfo_proc info;
		if(pid > 1 && pid != getpid() && get_process_info(pid, info) && info.kp_eproc.e_ucred.cr_uid == getuid())
		{
			res._pid   = pid;
			res._start = info.kp_proc.p_starttime;
		}
		return res;
	}

	bool process_t::started_after (timeval const& time) const
	{
		return _pid > 1 && !timercmp(&_start, &time, <);
	}

	bool process_t::is_running () const
	{
		kinfo_proc info;
		return _pid > 1 && get_process_info(_pid, info) && info.kp_proc.p_stat != SZOMB && timercmp(&info.kp_proc.p_starttime, &_start, ==);
	}

	void process_t::kill () const
	{
		if(is_running())
			::kill(_pid, SIGKILL);
	}

} /* dap */
