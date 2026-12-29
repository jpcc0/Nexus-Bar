#pragma once
#include <stdint.h>
typedef struct { uint64_t used,total; char kind; } CoreTicks;
typedef struct { char name[32]; int up; uint64_t rx,tx; } LinkStat;
typedef struct { char name[64]; int pid; uint64_t cpu,bytes; } ProcessStat;
int nb_cpu(CoreTicks *out, int capacity);
int nb_links(LinkStat *out, int capacity);
int nb_processes(ProcessStat *out, int capacity);
int nb_memory(double *bytes, double *swap);
int nb_pressure(void);
double nb_uptime(void);
double nb_dns(const char *name);
double nb_cost(int children);
double nb_peak(void);
