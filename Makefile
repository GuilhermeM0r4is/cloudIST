.PHONY: all clean

all:
	$(MAKE) -C client
	$(MAKE) -C cloudIst

clean:
	$(MAKE) -C client clean
	$(MAKE) -C cloudIst clean
