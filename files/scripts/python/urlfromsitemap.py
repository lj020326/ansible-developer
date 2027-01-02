#!/usr/bin/python
import argparse
import logging
import sys
import xml.etree.ElementTree as ET

logger = logging.getLogger(__name__)

# Paolo Frigo, https://www.scriptinglibrary.com

parser = argparse.ArgumentParser(
    description='THIS SCRIPTS PRINTS ALL URLs IN THE SITEMAP.XML FILE',
    usage="./urlfromsitemap.py sitemap.xml ",
    epilog='Author: Paolo Frigo',
)

parser.add_argument('sitemap', default='sitemap.xml', help='sitemap.xml')
args = parser.parse_args()

try:
    tree = ET.parse(args.sitemap)
    root = tree.getroot()

    for child in root:
        print(child[0].text)

except Exception:
    logger.exception('Failed to process %s', args.sitemap)
    sys.exit(1)
