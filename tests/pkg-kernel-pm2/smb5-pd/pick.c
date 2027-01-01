#include <stdio.h>
#include <stdbool.h>

#include "smb5_stub.h"
#include "pick_gen.inc"

static int failures;

static void check(int line, const struct smb5_port_state *st, unsigned int ua,
		  int type, bool want_bc12_off, bool rerun_allowed)
{
	struct smb5_pick p = smb5_pick(st);

	if (p.ua != ua || p.type != type || p.want_bc12_off != want_bc12_off ||
	    p.rerun_allowed != rerun_allowed) {
		printf("line %d: got ua %u type %d bc12 off %d rerun %d, want ua %u type %d bc12 off %d rerun %d\n",
		       line, p.ua, p.type, p.want_bc12_off, p.rerun_allowed, ua,
		       type, want_bc12_off, rerun_allowed);
		failures++;
	}
}

static void check_allow(int line, int tcpm_uv, int tcpm_ua, unsigned int ua,
			u8 allow)
{
	struct smb5_port_state st = {
		.usbin = true,
		.tcpm_online = true,
		.tcpm_type = POWER_SUPPLY_USB_TYPE_PD,
		.tcpm_ua = tcpm_ua,
		.tcpm_uv = tcpm_uv,
	};
	struct smb5_pick p = smb5_pick(&st);

	if (p.ua != ua || p.adapter_allow != allow) {
		printf("line %d: got ua %u allow %u, want ua %u allow %u\n",
		       line, p.ua, p.adapter_allow, ua, allow);
		failures++;
	}
}

static void check_die(int line, unsigned int stat, int uv, bool hot,
		      unsigned int ua, bool want_hot)
{
	unsigned int got = smb5_die_limit(stat, uv, &hot);

	if (got != ua || hot != want_hot) {
		printf("line %d: got limit %u hot %d, want %u hot %d\n", line,
		       got, hot, ua, want_hot);
		failures++;
	}
}

static void check_conn(int line, unsigned long now, unsigned int stat,
		       unsigned int icl, unsigned int limit, unsigned long next,
		       unsigned int want, unsigned long want_next)
{
	unsigned int got = smb5_conn_step(now, stat, icl, limit, &next);

	if (got != want || next != want_next) {
		printf("line %d: got limit %u next %lu, want %u next %lu\n",
		       line, got, next, want, want_next);
		failures++;
	}
}

static struct smb5_port_state base(void)
{
	return (struct smb5_port_state) {
		.usbin = true,
		.apsd_done = true,
		.apsd_result = POWER_SUPPLY_USB_TYPE_SDP,
	};
}

int main(void)
{
	struct smb5_port_state st;

	st = base();
	st.otg = true;
	st.tcpm_online = true;
	st.tcpm_type = POWER_SUPPLY_USB_TYPE_PD;
	st.tcpm_ua = 3000000;
	st.bc12_off = true;
	check(__LINE__, &st, 500000, POWER_SUPPLY_USB_TYPE_UNKNOWN, true, false);

	st = base();
	st.usbin = false;
	st.tcpm_online = true;
	st.tcpm_type = POWER_SUPPLY_USB_TYPE_PD;
	st.tcpm_ua = 3000000;
	check(__LINE__, &st, 500000, POWER_SUPPLY_USB_TYPE_UNKNOWN, false, false);

	st = base();
	st.tcpm_online = true;
	st.tcpm_type = POWER_SUPPLY_USB_TYPE_PD;
	st.tcpm_ua = 3000000;
	check(__LINE__, &st, 3000000, POWER_SUPPLY_USB_TYPE_PD, true, false);

	st = base();
	st.tcpm_online = true;
	st.tcpm_type = POWER_SUPPLY_USB_TYPE_PD;
	st.tcpm_ua = 5000000;
	check(__LINE__, &st, 3000000, POWER_SUPPLY_USB_TYPE_PD, true, false);

	st = base();
	st.tcpm_online = true;
	st.tcpm_type = POWER_SUPPLY_USB_TYPE_PD_PPS;
	st.tcpm_ua = 3000000;
	check(__LINE__, &st, 3000000, POWER_SUPPLY_USB_TYPE_PD_PPS, true, false);

	st = base();
	st.tcpm_online = true;
	st.tcpm_type = POWER_SUPPLY_USB_TYPE_PD_SPR_AVS;
	st.tcpm_ua = 3000000;
	check(__LINE__, &st, 3000000, POWER_SUPPLY_USB_TYPE_PD_SPR_AVS, true,
	      false);

	st = base();
	st.tcpm_online = true;
	st.tcpm_type = POWER_SUPPLY_USB_TYPE_PD_PPS_SPR_AVS;
	st.tcpm_ua = 3000000;
	check(__LINE__, &st, 3000000, POWER_SUPPLY_USB_TYPE_PD_PPS_SPR_AVS, true,
	      false);

	st = base();
	st.tcpm_online = true;
	st.tcpm_type = POWER_SUPPLY_USB_TYPE_PD;
	st.tcpm_ua = 1500000;
	check(__LINE__, &st, 1500000, POWER_SUPPLY_USB_TYPE_PD, true, false);

	st = base();
	st.tcpm_online = true;
	st.tcpm_type = POWER_SUPPLY_USB_TYPE_C;
	st.tcpm_ua = 1500000;
	st.apsd_result = POWER_SUPPLY_USB_TYPE_DCP;
	check(__LINE__, &st, 1500000, POWER_SUPPLY_USB_TYPE_C, false, false);

	st = base();
	st.tcpm_online = true;
	st.tcpm_type = POWER_SUPPLY_USB_TYPE_C;
	st.tcpm_ua = 3000000;
	check(__LINE__, &st, 3000000, POWER_SUPPLY_USB_TYPE_C, false, false);

	st = base();
	st.tcpm_online = true;
	st.tcpm_type = POWER_SUPPLY_USB_TYPE_PD;
	st.tcpm_ua = 0;
	st.bc12_off = true;
	check(__LINE__, &st, 250000, POWER_SUPPLY_USB_TYPE_PD, true, false);

	st = base();
	st.tcpm_online = true;
	st.tcpm_type = POWER_SUPPLY_USB_TYPE_PD;
	st.tcpm_ua = 0;
	st.apsd_result = POWER_SUPPLY_USB_TYPE_DCP;
	check(__LINE__, &st, 250000, POWER_SUPPLY_USB_TYPE_PD, true, false);

	st = base();
	st.bc12_off = true;
	st.apsd_done = false;
	st.apsd_result = POWER_SUPPLY_USB_TYPE_UNKNOWN;
	check(__LINE__, &st, 500000, POWER_SUPPLY_USB_TYPE_UNKNOWN, true, false);

	st = base();
	st.tcpm_err = true;
	st.tcpm_type = POWER_SUPPLY_USB_TYPE_PD;
	st.tcpm_ua = 3000000;
	st.apsd_result = POWER_SUPPLY_USB_TYPE_DCP;
	check(__LINE__, &st, 3000000, POWER_SUPPLY_USB_TYPE_DCP, false, false);

	st = base();
	st.apsd_result = POWER_SUPPLY_USB_TYPE_CDP;
	check(__LINE__, &st, 1500000, POWER_SUPPLY_USB_TYPE_CDP, false, false);

	st = base();
	check(__LINE__, &st, 500000, POWER_SUPPLY_USB_TYPE_SDP, false, false);

	st = base();
	st.apsd_done = false;
	st.apsd_result = POWER_SUPPLY_USB_TYPE_UNKNOWN;
	check(__LINE__, &st, 500000, POWER_SUPPLY_USB_TYPE_UNKNOWN, false, true);

	st = base();
	st.tcpm_online = true;
	st.tcpm_type = POWER_SUPPLY_USB_TYPE_UNKNOWN;
	st.tcpm_ua = 0;
	st.apsd_done = false;
	st.apsd_result = POWER_SUPPLY_USB_TYPE_UNKNOWN;
	check(__LINE__, &st, 500000, POWER_SUPPLY_USB_TYPE_UNKNOWN, false, true);

	check_allow(__LINE__, 5000000, 0, 250000, ADAPTER_ALLOW_CONTINUOUS);
	check_allow(__LINE__, 5000000, 277000, 277000, ADAPTER_ALLOW_CONTINUOUS);
	check_allow(__LINE__, 9000000, 277000, 277000, ADAPTER_ALLOW_CONTINUOUS);
	check_allow(__LINE__, 5000000, 2000000, 2000000, 0);
	check_allow(__LINE__, 5000000, 3000000, 3000000, 0);
	check_allow(__LINE__, 9000000, 2000000, 2000000, ADAPTER_ALLOW_9V);
	check_allow(__LINE__, 9000000, 3000000, 3000000, ADAPTER_ALLOW_9V);
	check_allow(__LINE__, 9020000, 3000000, 3000000, 0);
	check_allow(__LINE__, 12000000, 3000000, 3000000, 0);

	check_die(__LINE__, 0, 9000000, false, UINT_MAX, false);
	check_die(__LINE__, 1, 9000000, false, UINT_MAX, false);
	check_die(__LINE__, 3, 9000000, false, 1666000, true);
	check_die(__LINE__, 1, 9000000, true, 1666000, true);
	check_die(__LINE__, 0, 9000000, true, UINT_MAX, false);
	check_die(__LINE__, 3, 5000000, false, UINT_MAX, true);
	check_die(__LINE__, 7, 5000000, false, 500000, true);
	check_die(__LINE__, 7, 9000000, false, 500000, true);

	check_conn(__LINE__, 9000, 0, 3000000, UINT_MAX, 0, UINT_MAX, 0);
	check_conn(__LINE__, 9000, 1, 3000000, UINT_MAX, 0, UINT_MAX, 0);
	check_conn(__LINE__, 9000, 3, 3000000, UINT_MAX, 99000, 2800000, 12000);
	check_conn(__LINE__, 11999, 3, 3000000, 2800000, 12000, 2800000, 12000);
	check_conn(__LINE__, 12000, 3, 3000000, 2800000, 12000, 2600000, 15000);
	check_conn(__LINE__, 12000, 3, 1500000, 2800000, 12000, 1300000, 15000);
	check_conn(__LINE__, 12000, 3, 3000000, 600000, 12000, 500000, 15000);
	check_conn(__LINE__, 12000, 3, 250000, UINT_MAX, 0, UINT_MAX, 0);
	check_conn(__LINE__, 12000, 1, 3000000, 2600000, 12000, 2600000, 12000);
	check_conn(__LINE__, 12000, 0, 3000000, 2600000, 12000, 2700000, 18000);
	check_conn(__LINE__, 12000, 0, 3000000, 2900000, 12000, UINT_MAX, 18000);
	check_conn(__LINE__, 12000, 7, 3000000, UINT_MAX, 99000, 2800000, 15000);

	if (failures)
		return 1;

	printf("pick ok\n");
	return 0;
}
