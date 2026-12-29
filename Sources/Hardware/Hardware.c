#include "Hardware.h"
#include <mach/mach.h>
#include <mach/mach_time.h>
#include <sys/sysctl.h>
#include <libproc.h>
#include <ifaddrs.h>
#include <net/if.h>
#include <netdb.h>
#include <time.h>
#include <stdlib.h>
#include <string.h>
#include <IOKit/IOKitLib.h>

int nb_cpu(CoreTicks *out, int capacity) {
    natural_t cores = 0;
    processor_info_array_t info = NULL;
    mach_msg_type_number_t count = 0;
    mach_port_t host = mach_host_self();
    kern_return_t result = host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &cores, &info, &count);
    mach_port_deallocate(mach_task_self(), host);
    if (result != KERN_SUCCESS) return 0;
    int n = cores < capacity ? cores : capacity;
    for (int i=0; i<n; i++) {
        unsigned *ticks = ((processor_cpu_load_info_t)info)[i].cpu_ticks;
        out[i].used = (uint64_t)ticks[CPU_STATE_USER]+ticks[CPU_STATE_SYSTEM]+ticks[CPU_STATE_NICE];
        out[i].total = out[i].used + ticks[CPU_STATE_IDLE];
    }
    vm_deallocate(mach_task_self(), (vm_address_t)info, count*sizeof(integer_t));
    return n;
}

int nb_memory(double *bytes, double *swap) {
    vm_statistics64_data_t vm;
    mach_msg_type_number_t count = HOST_VM_INFO64_COUNT;
    mach_port_t host = mach_host_self();
    kern_return_t result = host_statistics64(host, HOST_VM_INFO64, (host_info64_t)&vm, &count);
    mach_port_deallocate(mach_task_self(),host);
    if (result != KERN_SUCCESS) return 0;
    *bytes = ((double)vm.internal_page_count + vm.wire_count + vm.compressor_page_count - vm.purgeable_count)*vm_kernel_page_size;
    struct xsw_usage usage;
    size_t size = sizeof(usage);
    *swap = sysctlbyname("vm.swapusage",&usage,&size,NULL,0)==0 ? (double)usage.xsu_used : -1.0;
    return 1;
}
int nb_pressure(void) {
    int value = 0;
    size_t size = sizeof(value);
    return sysctlbyname("kern.memorystatus_vm_pressure_level",&value,&size,NULL,0)==0 ? value : 0;
}
double nb_uptime(void) {
    struct timeval boot;
    size_t size = sizeof(boot);
    return sysctlbyname("kern.boottime",&boot,&size,NULL,0)==0 ? difftime(time(NULL),boot.tv_sec) : (double)clock_gettime_nsec_np(CLOCK_MONOTONIC)/1e9;
}

int nb_links(LinkStat *out, int capacity) {
    struct ifaddrs *start;
    if (getifaddrs(&start)) return 0;
    int n = 0;
    for (struct ifaddrs *p=start; p && n<capacity; p=p->ifa_next) {
        if (!p->ifa_addr || p->ifa_addr->sa_family!=AF_LINK || !p->ifa_data || p->ifa_flags&IFF_LOOPBACK) continue;
        struct if_data *d = p->ifa_data;
        strlcpy(out[n].name,p->ifa_name,sizeof(out[n].name));
        out[n].up = (p->ifa_flags & IFF_UP) && (p->ifa_flags & IFF_RUNNING);
        out[n].rx = d->ifi_ibytes;
        out[n].tx = d->ifi_obytes;
        n++;
    }
    return n;
}
int nb_processes(ProcessStat *out, int capacity) {
    mach_timebase_info_data_t scale;
    if (mach_timebase_info(&scale) != KERN_SUCCESS || !scale.denom) return 0;
    int *ids = calloc(capacity,sizeof(int));
    if (!ids) return 0;
    int count = proc_listallpids(ids,capacity*sizeof(int)), n = 0;
    for (int i=0; i<count && i<capacity; i++) {
        struct proc_taskinfo t;
        if (ids[i]<=0 || proc_pidinfo(ids[i],PROC_PIDTASKINFO,0,&t,sizeof(t))!=sizeof(t)) continue;
        if (proc_name(ids[i],out[n].name,sizeof(out[n].name))<=0) continue;
        out[n].pid=ids[i];
        // PROC_PIDTASKINFO reports Mach ticks. Swift expects cumulative nanoseconds.
        __uint128_t ticks = (__uint128_t)t.pti_total_user + t.pti_total_system;
        out[n].cpu = (uint64_t)(ticks * scale.numer / scale.denom);
        out[n].bytes=t.pti_resident_size;
        n++;
    }
    free(ids);
    return n;
}
double nb_dns(const char *name) {
    struct addrinfo *addr = NULL;
    uint64_t start = clock_gettime_nsec_np(CLOCK_MONOTONIC);
    if (getaddrinfo(name,NULL,NULL,&addr)) return -1;
    freeaddrinfo(addr);
    return (clock_gettime_nsec_np(CLOCK_MONOTONIC)-start)/1e6;
}
#include <sys/resource.h>
double nb_cost(int children) {
    struct rusage r = {0};
    getrusage(children ? RUSAGE_CHILDREN : RUSAGE_SELF,&r);
    return r.ru_utime.tv_sec+r.ru_stime.tv_sec+(r.ru_utime.tv_usec+r.ru_stime.tv_usec)/1e6;
}
double nb_peak(void) {
    struct rusage r = {0};
    getrusage(RUSAGE_SELF,&r);
    return r.ru_maxrss/1048576.0;
}
