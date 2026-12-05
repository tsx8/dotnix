import ../../modules/storage/layout.nix {
  system = {
    device = "/dev/disk/by-id/nvme-Firebat_FETE34-1TB_20230513000292";
    labelPrefix = "firebat";
  };
  data = {
    device = "/dev/disk/by-id/nvme-Asgard_AN4.0_1TNVMe-M.2_80_202302200481";
    labelPrefix = "asgard";
  };
}
