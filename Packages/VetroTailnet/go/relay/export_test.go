package relay

func WithFlowSourcePort(cfg Config, port uint16) Config {
	cfg.flowSourcePort = port
	return cfg
}
