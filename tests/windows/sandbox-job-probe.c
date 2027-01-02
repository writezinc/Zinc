/* Diagnostic launcher for testing job limits around a candidate executor. */
#ifndef UNICODE
#define UNICODE
#endif
#ifndef _UNICODE
#define _UNICODE
#endif
#include <windows.h>
#include <stdio.h>
#include <stdlib.h>
#include <wchar.h>

int wmain(int argc, wchar_t **argv) {
    if (argc != 5) return 64;
    HANDLE job = CreateJobObjectW(NULL, NULL);
    if (!job) return 65;
    JOBOBJECT_EXTENDED_LIMIT_INFORMATION limits = {0};
    limits.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE |
        JOB_OBJECT_LIMIT_ACTIVE_PROCESS | JOB_OBJECT_LIMIT_JOB_MEMORY | JOB_OBJECT_LIMIT_JOB_TIME;
    limits.BasicLimitInformation.ActiveProcessLimit = 2048;
    limits.BasicLimitInformation.PerJobUserTimeLimit.QuadPart = 300LL * 10000000LL;
    limits.JobMemoryLimit = (SIZE_T)_wtoi(argv[4]) * 1024 * 1024;
    if (!SetInformationJobObject(job, JobObjectExtendedLimitInformation, &limits, sizeof(limits))) {
        CloseHandle(job); return 66;
    }
    size_t cap = wcslen(argv[1]) + wcslen(argv[2]) + 16;
    wchar_t *line = calloc(cap, sizeof(*line));
    if (!line) { CloseHandle(job); return 67; }
    _snwprintf(line, cap, L"\"%ls\" \"%ls\"", argv[1], argv[2]);
    STARTUPINFOW startup = {0}; startup.cb = sizeof(startup);
    PROCESS_INFORMATION child = {0};
    if (!CreateProcessW(argv[1], line, NULL, NULL, TRUE, CREATE_SUSPENDED, NULL, NULL, &startup, &child)) {
        free(line); CloseHandle(job); return 68;
    }
    free(line);
    if (!AssignProcessToJobObject(job, child.hProcess)) {
        TerminateProcess(child.hProcess, 69); CloseHandle(child.hThread);
        CloseHandle(child.hProcess); CloseHandle(job); return 69;
    }
    ResumeThread(child.hThread);
    DWORD wait = WaitForSingleObject(child.hProcess, (DWORD)_wtoi(argv[3]));
    DWORD status = 70;
    if (wait == WAIT_OBJECT_0) GetExitCodeProcess(child.hProcess, &status);
    else { TerminateJobObject(job, 124); status = 124; }
    CloseHandle(child.hThread); CloseHandle(child.hProcess); CloseHandle(job);
    return (int)status;
}
