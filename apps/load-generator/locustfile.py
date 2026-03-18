"""
Locust load test for ShopScale e-commerce demo.
Generates realistic e-commerce traffic patterns.
"""

import os
import random
from dotenv import load_dotenv
from locust import HttpUser, task, between

load_dotenv()


class ShopUser(HttpUser):
    """
    Simulates a realistic e-commerce user browsing, adding items to cart,
    and occasionally checking out.
    """

    wait_time = between(1, 3)
    host = os.getenv("TARGET_HOST", "http://web-frontend:8080")

    def on_start(self):
        """Called when a simulated user starts - do initial browse."""
        self.browse_products()

    @task(5)
    def browse_products(self):
        """
        Browse the homepage - most common action.
        Weight: 5 (highest)
        """
        self.client.get("/")

    @task(3)
    def view_product(self):
        """
        View product catalog - moderate frequency.
        Weight: 3
        """
        self.client.get("/products")

    @task(2)
    def add_to_cart(self):
        """
        Add a random product to cart - less frequent.
        Weight: 2
        """
        product_id = random.randint(1, 6)
        quantity = random.randint(1, 3)

        self.client.post(
            "/add-to-cart",
            json={
                "product_id": product_id,
                "quantity": quantity
            }
        )

    @task(1)
    def checkout(self):
        """
        Complete checkout - least frequent action.
        Weight: 1 (lowest)
        """
        self.client.post(
            "/checkout",
            json={}
        )
