/*
 *  Copyright (C) 2013 Gabor Juhos <juhosg@openwrt.org>
 *  Copyright (C) 2014 Felix Fietkau <nbd@nbd.name>
 *
 *  This program is free software; you can redistribute it and/or modify it
 *  under the terms of the GNU General Public License version 2 as published
 *  by the Free Software Foundation.
 *
 */

#define pr_fmt(fmt)	KBUILD_MODNAME ": " fmt

#include <linux/module.h>
#include <linux/init.h>
#include <linux/kernel.h>
#include <linux/root_dev.h>
#include <linux/slab.h>
#include <linux/mtd/mtd.h>
#include <linux/mtd/partitions.h>
#include <linux/byteorder/generic.h>
#include <linux/of.h>

#include "mtdsplit.h"

#define TRX_MAGIC   0x32524448  /* "HDR2" */

struct trx_header {
	uint32_t magic;
	uint32_t header_len;
	uint32_t total_len;
	uint32_t crc32;
	char     version[32];
	char     customer_ver[32];
	uint32_t kernel_len;
	uint32_t rootfs_len;
	uint32_t romfile_len;
	char     model[32];
	uint32_t load_addr;
	char     reserved[128];
} __attribute__((packed));

struct boot_info {
	struct {
		uint8_t committed;
		uint8_t active;
		uint8_t valid;
	} image[2];
	uint8_t active_flag;
	uint8_t csum;
} __attribute__((packed));

static int trx_read(struct mtd_info *mtd, void *data, size_t len) {
	size_t retlen;
	int ret;

	ret = mtd_read(mtd, 0, len, &retlen, (u_char *) data);
	if (ret) {
		pr_err("read error in \"%s\"\n", mtd->name);
		return ret;
	}

	if (retlen != len) {
		pr_err("short read in \"%s\"\n", mtd->name);
		return -EIO;
	}

	return 0;
}

static uint8_t trx_csum(void *buf, size_t len) {
	size_t i;
	uint8_t sum = 0;
	uint8_t *b = buf;

	for (i = 0; i < len; i++, b++)
		sum += *b;

	return sum;
}

static bool trx_is_active_image(struct mtd_info *mtd) {
	struct device_node *np = mtd_get_of_node(mtd);
	struct device_node *np_bi = of_parse_phandle(np, "openwrt,trx-bootinfo", 0);
	struct mtd_info *romfile;
	struct boot_info bi;
	int ret;
	uint32_t bootnum, active;
	uint8_t csum;

	if (!np_bi)
		return false;

	ret = of_property_read_u32(np, "openwrt,trx-bootnum", &bootnum);
	if (ret)
		return false;

	romfile = of_get_mtd_device_by_node(np_bi);
	of_node_put(np_bi);
	if (IS_ERR(romfile))
		return false;

	ret = trx_read(romfile, &bi, sizeof(bi));
	if (ret)
		return false;

	csum = bi.csum;
	bi.csum = 0;
	if (trx_csum(&bi, sizeof(bi)) != csum) {
		pr_warn("no valid bootinfo checksum found in \"%s\"\n", romfile->name);
		active = 0;
	} else {
		active = (bi.image[1].active && bi.image[1].valid) ? 1 : 0;
	}

	return active == bootnum;
}

static int mtdsplit_parse_trx(struct mtd_info *mtd,
			      const struct mtd_partition **pparts,
			      struct mtd_part_parser_data *data) {
	struct mtd_partition *parts;
	struct trx_header hdr;
	int ret;

	ret = trx_read(mtd, &hdr, sizeof(hdr));
	if (ret)
		return ret;

	if (hdr.magic != TRX_MAGIC) {
		pr_err("no valid trx header found in \"%s\"\n", mtd->name);
		return -ENOENT;
	}

	if (hdr.header_len != sizeof(hdr)) {
		pr_err("invalid trx header found in \"%s\"\n", mtd->name);
		return -EINVAL;
	}

	if (hdr.total_len > mtd->size) {
		pr_err("trx image exceeds MTD device \"%s\"\n", mtd->name);
		return -EINVAL;
	}

	if (hdr.total_len == 0) {
		pr_err("no trx header found in \"%s\"\n", mtd->name);
		return -EINVAL;
	}

	if (hdr.rootfs_len == 0) {
		pr_err("no rootfs found in \"%s\"\n", mtd->name);
		return -ENOENT;
	}

	parts = kcalloc(2, sizeof(*parts), GFP_KERNEL);
	if (!parts)
		return -ENOMEM;

	parts[0].name = devm_kasprintf(&mtd->dev, GFP_KERNEL, "%s_%s",
				       mtd->name, KERNEL_PART_NAME);
	parts[0].offset = sizeof(hdr);
	parts[0].size = hdr.kernel_len;

	parts[1].name =  devm_kasprintf(&mtd->dev, GFP_KERNEL, "%s_%s",
				       mtd->name, ROOTFS_PART_NAME);
	parts[1].offset = sizeof(hdr) + hdr.kernel_len;
	parts[1].size = hdr.rootfs_len;

	*pparts = parts;

	if (trx_is_active_image(mtd)) {
		pr_info("setting mtd%d (%s) as root device\n", mtd->index, mtd->name);
		ROOT_DEV = MKDEV(MTD_BLOCK_MAJOR, mtd->index);
	}

	return 2;
}

static const struct of_device_id trx_parser_of_match_table[] = {
	{ .compatible = "openwrt,trx-v2" },
	{},
};
MODULE_DEVICE_TABLE(of, trx_parser_of_match_table);

static struct mtd_part_parser trx_parser = {
	.owner = THIS_MODULE,
	.name = "trx-fw",
	.of_match_table = trx_parser_of_match_table,
	.parse_fn = mtdsplit_parse_trx,
	.type = MTD_PARSER_TYPE_FIRMWARE,
};

module_mtd_part_parser(trx_parser);
