#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef unsigned int u32;
typedef unsigned int __be32;

#define MAX_PHANDLE_ARGS 16
#define be32_to_cpup(p) (*(p))
#define cpu_to_be32(v) (v)

struct device_node {
	u32 phandle;
	int cells;
};

static struct device_node nodes[4096];
static int nnodes;
static __be32 map[256];
static int map_cells;

static const void *of_get_property(const struct device_node *np, const char *name, int *len)
{
	*len = map_cells * sizeof(*map);
	return map;
}

static struct device_node *of_find_node_by_phandle(u32 phandle)
{
	for (int i = 0; i < nnodes; i++)
		if (nodes[i].phandle == phandle)
			return &nodes[i];
	return NULL;
}

static void of_node_put(struct device_node *np)
{
}

static int of_property_read_u32(const struct device_node *np, const char *name, u32 *value)
{
	if (np->cells < 0)
		return -1;
	*value = np->cells;
	return 0;
}

#include "iommu_map_gen.inc"

int main(int argc, char **argv)
{
	struct device_node *sup;

	while (nnodes < 4096 && scanf("%x %d", &nodes[nnodes].phandle, &nodes[nnodes].cells) == 2)
		nnodes++;
	for (int i = 1; i < argc && map_cells < 256; i++)
		map[map_cells++] = strtoul(argv[i], NULL, 16);
	for (int i = 0; i < 256 && (sup = parse_iommu_maps(NULL, "iommu-map", i)); i++)
		printf("%s%x:%d", i ? " " : "", sup->phandle, sup->cells);
	printf("\n");
	return 0;
}
